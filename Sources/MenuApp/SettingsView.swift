import SwiftUI
import RemoteCore

extension Hub {
    // Use a writable key path. Swift 6.3 can fail in IR generation while
    // converting a main-actor method to Binding's isolated Bool setter.
    var openAtLogin: Bool {
        get { loginEnabled }
        set { setLogin(newValue) }
    }
    var showUSB: Bool { preference == .usb || (preference == .automatic && usbInventory != .missing) }
    var showTransmitterPicker: Bool {
        preference != .usb && (transmitters.count > 1 || !transmitter.isEmpty || radioState == .ambiguous)
    }
}

private struct SettingsLabel: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 0) {
            configuration.label.font(.body)
            Spacer(minLength: 8)
            configuration.content
        }
    }
}

/// A grouped Form embeds a scroll view even when every row fits. These short
/// settings panes use their intrinsic height, including wrapped footers.
private struct SettingsGroups<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(sections: content) { section in
                VStack(alignment: .leading, spacing: 10) {
                    if !section.header.isEmpty {
                        section.header.font(.headline).padding(.horizontal, 10)
                    }
                    VStack(spacing: 0) {
                        ForEach(section.content) { row in
                            if row.id != section.content.first?.id { Divider() }
                            row.frame(maxWidth: .infinity, minHeight: 39, alignment: .leading)
                        }
                    }
                    .padding(.horizontal, 10)
                    .background(.background.secondary, in: .rect(cornerRadius: 12))
                    if !section.footer.isEmpty {
                        section.footer
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 10)
                    }
                }
            }
        }
        .labeledContentStyle(SettingsLabel())
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 20)
    }
}

struct SettingsView: View {
    @Bindable var hub: Hub
    nonisolated private struct Layout: Equatable, Sendable {
        let title: String
        let size: CGSize
    }

    var updateWindow: (String, NSSize) -> Void = { _, _ in }

    var body: some View {
        VStack(spacing: 0) {
            GlassTabs(selection: $hub.section)
                .disabled(hub.dictation.active && hub.dictation.automatic)
                .padding(.top, 10)
                .padding(.bottom, 10)
                .zIndex(1)
            Group {
                switch hub.section {
                case .device: Devices(hub: hub)
                case .shortcuts: Shortcuts(hub: hub)
                case .practice:
                    if let session = hub.calibration {
                        CalibrationPane(hub: hub, session: session)
                    } else {
                        ScrollView {
                            Practice(hub: hub).frame(maxWidth: .infinity).padding(.bottom, 18)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                    }
                }
            }
        }
        .onChange(of: AppLanguage.shared.choice) { hub.refreshGuideLanguage() }
        .frame(width: 480, height: hub.section == .practice ? 424 : nil, alignment: .top)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: Layout.self) { [title = hub.section.title] proxy in
            Layout(title: title, size: proxy.size)
        } action: { layout in
            updateWindow(layout.title, layout.size)
        }
        .alert(item: $hub.notice) { issue in
            Alert(title: Text(issue.title), message: Text(issue.detail), dismissButton: .default(Text("好")))
        }
        .environment(\.locale, AppLanguage.shared.locale)
    }
}

private struct Devices: View {
    @Bindable var hub: Hub
    @Bindable private var language = AppLanguage.shared
    @ViewState private var diagnostics = false
    @ViewState private var confirmReload = false

    @ViewBuilder private var bluetoothRow: some View {
        LabeledContent("蓝牙") {
            HStack(spacing: 9) {
                if hub.radioState == .live, !hub.paused {
                    Text(hub.deviceName).lineLimit(1).truncationMode(.middle)
                }
                if hub.paused || hub.bluetoothAccess {
                    Text(hub.bluetoothStatus).foregroundStyle(.secondary).fixedSize()
                }
                if hub.paused {
                    Button("启动监听") { hub.paused = false }
                } else if !hub.bluetoothAccess {
                    Button("允许访问…") { hub.grantBluetooth() }
                        .accessibilityLabel("允许蓝牙访问")
                } else if hub.requiresCalibration {
                    Button("校准…") { hub.startGuidedCalibration() }
                        .disabled(hub.update.installing)
                } else if hub.radioState != .busy && hub.radioState != .live && hub.radioState != .connecting && hub.radioState != .recovering &&
                            hub.radioState != .retrying && hub.radioState != .ambiguous {
                    Button("连接…") { hub.settings("com.apple.BluetoothSettings") }
                        .accessibilityLabel("打开蓝牙设置以连接发射器")
                }
            }
        }
    }

    var body: some View {
        SettingsGroups {
            Section {
                Picker("连接方式", selection: $hub.preference) {
                    Text("蓝牙优先").tag(Preference.automatic)
                    Text("仅蓝牙").tag(Preference.bluetooth)
                    Text("仅 USB").tag(Preference.usb)
                }
                .buttonStyle(.borderless)
                if hub.preference != .usb {
                    if hub.showTransmitterPicker {
                        Picker("发射器", selection: $hub.transmitter) {
                            Text("自动选择").tag("")
                            if !hub.transmitter.isEmpty
                                && !hub.transmitters.contains(where: { $0.id == hub.transmitter })
                            {
                                Text("已选发射器不在附近").tag(hub.transmitter)
                            }
                            ForEach(hub.transmitters) { Text($0.name).tag($0.id) }
                        }
                        .buttonStyle(.borderless)
                    }
                    bluetoothRow
                }
                if hub.showUSB {
                    LabeledContent("USB 接收器") {
                        if hub.paused && hub.preference == .usb {
                            HStack(spacing: 9) {
                                Text("已暂停").foregroundStyle(.secondary)
                                Button("启动监听") { hub.paused = false }
                            }
                        } else if let issue = hub.usbConnectionIssue {
                            Text(issue).foregroundStyle(.secondary)
                        } else if !hub.usbAttached {
                            Text("未连接").foregroundStyle(.secondary)
                        } else if !hub.usbAccess {
                            Button("允许输入监控…") { hub.grantUSB() }
                        } else if hub.usbState == .busy {
                            Button("重试连接") { hub.reconnect() }
                        } else {
                            Text(hub.link == .usb ? localized("已连接") : localized("已接入"))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } footer: {
                if let warning = hub.playbackWarning {
                    HStack(spacing: 10) {
                        Text(warning)
                        Spacer(minLength: 0)
                        Button("声音设置…") { hub.settings("com.apple.Sound-Settings.extension") }
                            .buttonStyle(.link)
                            .fixedSize()
                    }
                } else if let hint = hub.hint, !hub.showUSB || hint != hub.usbConnectionIssue {
                    Text(hint)
                }
            }
            Section {
                if hub.preference == .usb {
                    Toggle("直接使用 USB 麦克风", isOn: $hub.directUSBInput)
                        .help("直接使用 USB 麦克风时，仅使用听写快捷键。")
                        .toggleStyle(.switch)
                        .disabled(hub.dictation.active || hub.reloadingAudio)
                }
                if hub.usesDirectUSBInput {
                    LabeledContent("麦克风", value: hub.audio.receiver?.name ?? localized("未连接"))
                } else {
                    LabeledContent("虚拟麦克风") {
                        HStack(spacing: 9) {
                            if let level = hub.meter.level {
                                ProgressView(value: Double(level)).frame(width: 64)
                                    .accessibilityLabel("虚拟麦克风电平")
                                    .accessibilityValue(hub.meter.decibels)
                                    .help(hub.meter.decibels)
                            }
                            Text(hub.microphoneLabel)
                                .foregroundStyle(.secondary).help(hub.deviceNameHint)
                            if hub.reloadingAudio {
                                ProgressView().controlSize(.small)
                            } else if hub.audio.component.canReload {
                                Button("重启音频…") { confirmReload = true }
                                    .disabled(!hub.canReloadAudio)
                                    .alert("重启系统音频", isPresented: $confirmReload) {
                                        Button("取消", role: .cancel) {}
                                        Button("重启音频", role: .destructive) { hub.reloadAudio() }
                                    } message: {
                                        Text("所有应用的声音会短暂中断，需要管理员授权。也可以稍后重启 Mac。")
                                    }
                            } else if !hub.audio.inputReady {
                                Link("修复说明", destination: ProjectLinks.repair)
                            }
                        }
                    }
                }
                LabeledContent("辅助功能") {
                    if hub.shortcutAccess.granted {
                        HStack {
                            if hub.shortcutAccess == .t3Only { Text(verbatim: "T3 Code") }
                            Granted()
                        }
                    } else {
                        HStack(spacing: 9) {
                            if Focus.supportsScopedAccess {
                                Button { hub.requestT3Access() } label: { Text(verbatim: "T3 Code…") }
                            } else {
                                Text(hub.shortcutAccess == .waitingForPost ? localized("发键尚未就绪") : localized("发送快捷键必需"))
                                    .foregroundStyle(.secondary)
                            }
                            Button(hub.shortcutAccess == .waitingForPost ? localized("授权…") : localized("打开设置…")) { hub.grantShortcutAccess() }
                                .accessibilityLabel("授权辅助功能")
                        }
                    }
                }
                if hub.audio.inputReady && !hub.usesDirectUSBInput {
                    LabeledContent("全局听写") {
                        HStack(spacing: 9) {
                            Button {
                                hub.configureCodex()
                            } label: {
                                HStack(spacing: 4) {
                                    Text("配置 Codex")
                                    Image(systemName: "arrow.up.right").imageScale(.small)
                                        .accessibilityHidden(true)
                                }
                            }
                            .accessibilityLabel("配置 Codex")
                            .accessibilityHint(hub.codexHint(spoken: true))
                            .help(hub.codexHint())
                            .disabled(hub.dictation.active)
                            if hub.dictation.active && hub.dictation.automatic {
                                Button("结束测试") { hub.dictation.requestStop() }
                                    .disabled(hub.dictation.phase == .stopping)
                            } else {
                                Button("测试听写") { hub.testDictation() }
                                    .disabled(hub.dictation.active)
                                    .help("将启动真实的全局听写，声音由听写客户端处理。")
                            }
                        }
                        .disabled(hub.reloadingAudio || hub.showingGuide || hub.update.installing)
                    }
                }
                if hub.dictation.phase != .idle { DictationResult(hub: hub) }
                if hub.showUSB && hub.usbInventory != .multiple && !hub.usesDirectUSBInput {
                    LabeledContent("USB 音频转接") {
                        if hub.microphoneAllowed {
                            Granted()
                        } else {
                            Button("允许麦克风访问…") { hub.grantMicrophone() }
                        }
                    }
                }
            } footer: {
                if hub.usesDirectUSBInput {
                    Text("在听写应用中选择「Wireless Mic Rx」。短按配对键开始或结束听写。")
                } else if hub.dictation.phase == .idle && (!hub.audio.inputReady || hub.paused ||
                    hub.audio.virtualRunning && hub.stream == nil ||
                    hub.preference != .bluetooth && hub.usbAttached && !hub.microphoneAllowed) {
                    Text(hub.audioHint)
                }
            }
            Section {
                Picker("界面语言", selection: $language.choice) {
                    ForEach(AppLanguage.Choice.allCases, id: \.self) { option in
                        Text(verbatim: option.name).tag(option)
                    }
                }
                .buttonStyle(.borderless)
                Toggle("登录时打开", isOn: $hub.openAtLogin).controlSize(.mini)
                UpdateRow(hub: hub)
            } footer: {
                if hub.update.driverChanges && hub.update.phase == .found {
                    Text("更新音频组件需要管理员授权。系统可能要在下次重启后才能加载新版本。")
                }
                HStack {
                    Spacer()
                    Button("诊断…") { diagnostics.toggle() }
                        .buttonStyle(.link)
                        .disabled(hub.dictation.active || hub.reloadingAudio)
                        .popover(isPresented: $diagnostics) { Diagnostics(hub: hub) }
                }
            }
        }
        .toggleStyle(.switch)
        .onAppear {
            hub.refreshCodex(onAppearance: true)
            hub.checkShortcutAccess()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            hub.checkShortcutAccess()
        }
    }
}

private struct Granted: View {
    var body: some View {
        Label("已允许", systemImage: "checkmark.circle.fill")
            .foregroundStyle(.secondary)
            .font(.callout)
            .labelStyle(.titleAndIcon)
    }
}

private struct BeatPalette: View {
    @Binding var selection: BeatTint

    var body: some View {
        HStack(spacing: 3) {
            // Retain a previously chosen custom color until a preset is selected.
            if !BeatTint.presets.contains(where: { $0.tint == selection }) {
                swatch(selection, label: "已存颜色")
            }
            ForEach(BeatTint.presets, id: \.tint.rgb) { item in
                swatch(item.tint, label: item.label)
            }
        }
    }

    private func swatch(_ tint: BeatTint, label: LocalizedStringKey) -> some View {
        let selected = tint == selection
        return Button { selection = tint } label: {
            Circle()
                .fill(tint.color)
                .overlay(Circle().strokeBorder(.primary.opacity(0.18), lineWidth: 0.5))
                .frame(width: 20, height: 20)
                .overlay {
                    if selected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(tint.foreground)
                    }
                }
                .frame(width: 26, height: 28)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct Shortcuts: View {
    @Bindable var hub: Hub

    var body: some View {
        SettingsGroups {
            Section {
                Toggle("仅使用听写", isOn: $hub.dictationOnly)
                if hub.dictationOnly {
                    Toggle("T3 Code 听写后发送", isOn: $hub.sendAfterT3Dictation)
                } else {
                    Toggle("单击开始听写", isOn: $hub.quickStart)
                }
            } footer: {
                if hub.dictationOnly && hub.sendAfterT3Dictation {
                    Text("在空白的 T3 输入框中短按开始，再按停止。转写完成后自动发送。")
                } else if hub.dictationOnly {
                    Text("短按一次开始听写，再按一次结束。不显示菜单，也不触发发送或撤销。请勿快速双击。")
                } else if hub.quickStart {
                    Text("Codex 空闲时，短按一次开始听写。正在听写或状态不明时，短按唤醒菜单。")
                }
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
            .disabled(hub.editing != nil)
            Section {
                ForEach(hub.visibleActions, id: \.self) { gesture in
                    HStack {
                        ActionLabel(gesture: gesture, order: hub.dictationOnly ? nil : hub.order)
                        if gesture == .dictate, hub.editing == nil,
                           hub.bindings.shortcut(for: gesture, bundleID: "com.t3tools.t3code") != hub.bindings[gesture] {
                            Text(verbatim: "T3 Code  ⇧⌘D").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            hub.shortcutIssue = nil
                            hub.editing = hub.editing == gesture ? nil : gesture
                        } label: {
                            if hub.editing == gesture {
                                Text("按下快捷键…").foregroundStyle(.tint)
                                    .padding(.horizontal, 9).frame(height: 28)
                                    .background(Color.accentColor.opacity(0.10), in: .capsule)
                            } else {
                                Keycaps(shortcut: hub.bindings[gesture]).padding(.vertical, 4)
                            }
                        }
                        .accessibilityLabel(localized("更改\(hub.dictationOnly ? "" : hub.order.label(gesture))\(gesture.name)快捷键"))
                        .accessibilityValue(
                            hub.editing == gesture
                                ? localized("请按下快捷键，按 Esc 取消") : hub.bindings[gesture].spoken
                        )
                        .help("点击录入，Esc 取消")
                        .buttonStyle(.plain)
                    }
                    .frame(minHeight: 54)
                }
                if hub.dictationOnly, hub.bindings[.dictate] != Shortcut.standard(.dictate) {
                    Button("恢复听写快捷键") { hub.save(.standard(.dictate), for: .dictate) }
                        .disabled(hub.editing != nil)
                }
            } header: {
                Text("配对键")
            } footer: {
                // Keep the full hint in the layout while recording or reporting an error.
                ZStack(alignment: .topLeading) {
                    let showHint = hub.editing == nil && hub.shortcutIssue == nil
                    Text(
                        localized(
                            "点击右侧按键更改。请将全局听写快捷键也设为 \(hub.bindings[.dictate].keycaps.joined())，选择按一次开始、再按一次结束。")
                    )
                    .opacity(showHint ? 1 : 0)
                    .accessibilityHidden(!showHint)
                    if let issue = hub.shortcutIssue {
                        Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.primary)
                    } else if hub.editing != nil {
                        Text("按下组合键，或轻点一个修饰键。按 Esc 取消。")
                    }
                }
            }
            if !hub.dictationOnly {
                Section {
                    Picker("节拍顺序", selection: $hub.order) {
                        ForEach(BeatOrder.choices, id: \.self) { order in
                            Text(order.title).tag(order)
                        }
                    }
                    .buttonStyle(.borderless)
                    .disabled(hub.editing != nil)
                    LabeledContent("高亮颜色") {
                        BeatPalette(selection: $hub.beatTint)
                    }
                    Picker("每拍时长", selection: $hub.pace) {
                        if hub.usesBluetoothTiming {
                            Text("快 · 750 ms").tag(Pace.fast)
                            Text("标准 · 850 ms").tag(Pace.normal)
                            Text("慢 · 1000 ms").tag(Pace.relaxed)
                        } else {
                            Text("快 · 400 ms").tag(Pace.fast)
                            Text("标准 · 500 ms").tag(Pace.normal)
                            Text("慢 · 650 ms").tag(Pace.relaxed)
                        }
                    }
                    .buttonStyle(.borderless)
                    if hub.bindings != Bindings() {
                        Button("恢复默认快捷键") { hub.resetBindings() }.disabled(hub.editing != nil)
                    }
                } footer: {
                    Text("按一下唤醒，目标图标亮起时再按一下确认。不再按就取消。请勿快速双击，以免切换连接模式。")
                }
            }
        }
        .background(KeyRecorder(hub: hub, recording: hub.editing))
        .onChange(of: hub.shortcutIssue) { _, issue in
            if let issue { AccessibilityNotification.Announcement(issue).post() }
        }
    }
}

private struct Practice: View {
    let hub: Hub
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        VStack(spacing: 12) {
            if hub.practicing {
                PracticeMic(count: hub.taps) { hub.tap() }
            }

            PracticeCards(hub: hub, result: hub.result)
                .animation(reduced ? nil : .snappy(duration: 0.14), value: hub.taps)
                .animation(reduced ? nil : .snappy(duration: 0.14), value: hub.resultIndex)
            if hub.dictationOnly || hub.quickStart {
                Text(hub.practiceListening ? "试按 · 听写中" : "试按 · 未听写")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if hub.stream != nil {
                ProgressView(value: Double(hub.meter.level ?? 0))
                    .frame(width: 130).tint(.green)
                    .accessibilityLabel("虚拟麦克风电平")
            }
            HStack(spacing: 12) {
                if hub.canCalibrate {
                    Button(hub.calibratedDelay == nil ? "校准…" : "重新校准…") { hub.beginCalibration() }
                        .help("用蓝牙直连发射器后，校准配对键的响应时间。")
                }
                Button("结束试按") { hub.section = .device }
            }
            .controlSize(.large)
        }
        .padding(.top, 3)
        .onChange(of: hub.resultIndex) { _, _ in
            if let result = hub.result {
                AccessibilityNotification.Announcement(hub.dictationOnly ? result.name : localized("识别为\(hub.order.label(result))，\(result.name)")).post()
            }
        }
    }
}

private struct PracticeCards: View {
    let hub: Hub
    let result: TapAction?

    var body: some View {
        HStack(spacing: 16) {
            ForEach(hub.visibleActions, id: \.self) { gesture in
                let selected = result == gesture
                VStack(spacing: 8) {
                    Image(systemName: gesture.symbol).foregroundStyle(selected ? Color.accentColor : .secondary).accessibilityHidden(true)
                    Text(hub.dictationOnly ? gesture.name : hub.order.label(gesture) + " · " + gesture.name).fontWeight(.medium)
                    Keycaps(shortcut: hub.bindings[gesture])
                }
                .padding(.vertical, 12)
                .frame(width: 122)
                .background(selected ? Color.accentColor.opacity(0.09) : .clear, in: .rect(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(selected ? Color.accentColor : .clear))
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }
    }
}

struct CalibrationPane: View {
    let hub: Hub
    let session: Calibration

    private var title: String {
        switch session.phase {
        case .complete: return localized("校准完成")
        case .failed: return localized("未能确认节奏")
        case .resting:
            if session.round == 0 { return localized("准备校准") }
            if let action = session.recognized { return localized("识别为「\(action.name)」") }
            return localized("已记录")
        case .ready, .active:
            if let action = session.target { return localized("请选择「\(action.name)」") }
            return localized("只唤醒，不确认")
        }
    }

    private var hint: String {
        switch session.phase {
        case .complete: localized("此节奏将用于当前发射器的试按和正式操作。")
        case .failed: localized("原设置未变。请保持连接，按提示重试。")
        case .resting: localized("等下一条提示再按。校准期间不会发出快捷键。")
        case .ready, .active:
            session.target == nil
                ? localized("短按一次配对键，等选择条自行消失。")
                : localized("短按配对键唤醒，目标亮起时再短按一次。")
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            if hub.requiresCalibration {
                Text("完成蓝牙校准后，才能用配对键发送快捷键。")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            ProgressView(value: Double(session.phase == .complete ? 7 : session.round), total: 7)
                .frame(width: 168)
                .accessibilityLabel("校准进度")
            Spacer(minLength: 0)
            Text(title).font(.title2.weight(.semibold))
            Text(hint).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .frame(width: 390, height: 36)
            // Reserve the slot between rounds so neither cue nor controls move.
            ZStack {
                if let beat = session.beat {
                    BeatAnimation(beat: beat, tint: hub.beatTint)
                        .scaleEffect(1.5)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: 168, height: 45)
            PracticeCards(hub: hub, result: session.recognized)
            Spacer(minLength: 0)
            HStack(spacing: 12) {
                if hub.calibratedDelay != nil {
                    Button("清除校准") { hub.resetCalibration() }
                }
                Button("取消") { hub.cancelCalibration() }.keyboardShortcut(.cancelAction)
                if session.phase == .failed {
                    Button("重试") { hub.beginCalibration() }.buttonStyle(.borderedProminent)
                } else if session.phase == .complete {
                    Button("使用此节奏") { hub.applyCalibration() }.buttonStyle(.borderedProminent)
                }
            }
            .controlSize(.large)
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: title) { _, message in AccessibilityNotification.Announcement(message).post() }
    }
}
