import AppKit
import AVFoundation
import MicAudio
import CoreBluetooth
import Observation
import ServiceManagement
import RemoteCore

extension TapAction {
    var name: String {
        switch self {
        case .dictate: localized("听写")
        case .send: localized("发送")
        case .undo: localized("撤销")
        }
    }
}

extension BeatOrder {
    var title: String { actions.map(\.name).joined(separator: " → ") }

    func label(_ action: TapAction) -> String {
        switch actions.firstIndex(of: action) {
        case 0: localized("第一拍")
        case 1: localized("第二拍")
        default: localized("第三拍")
        }
    }
}

@Observable
final class Hub {
    @ObservationIgnored private let bluetooth = Bluetooth()
    @ObservationIgnored private let usb = USB()
    @ObservationIgnored private let routes = AudioRoutes()
    @ObservationIgnored private let input: Interaction
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var ticker: Timer?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var lockTokens: [NSObjectProtocol] = []
    @ObservationIgnored private var lifecycleActive = false
    private var guide: CodexSetup?
    var showingGuide: Bool { guide != nil }
    var requiresCalibration: Bool { !dictationOnly && link == .bluetooth && calibratedDelay == nil }
    var controlsEnabled: Bool { link != nil && !paused && !suspended && !requiresCalibration }
    let update: SoftwareUpdate
    private(set) var reconnects = 0
    private(set) var audioFailures = 0
    private(set) var lastDelivery: DeliveryStatus = .none
    private(set) var withheld = 0
    @ObservationIgnored var displayBlocked: () -> Void = {}
    private(set) var interruptedReports = 0
    private enum Suspension { case session, displays, system, lock }
    @ObservationIgnored private var suspensions: Set<Suspension> = []
    private var suspended: Bool { !suspensions.isEmpty }
    @ObservationIgnored private var refreshing = false
    @ObservationIgnored private var lastInventory = 0
    @ObservationIgnored private var closingDevices = false
    @ObservationIgnored private let writer = AudioWriter()
    @ObservationIgnored private let receiver = ReceiverAudio()
    @ObservationIgnored private var retryAudioAt = 0
    @ObservationIgnored private var failedRoute: AudioRoute?
    private(set) var stream: AudioRoute?
    private(set) var microphoneAllowed = false

    var preference: Preference {
        didSet {
            guard preference != oldValue else { return }
            defaults.set(preference.rawValue, forKey: "link")
            reconnect()
        }
    }
    var directUSBInput: Bool {
        didSet {
            guard directUSBInput != oldValue else { return }
            defaults.set(directUSBInput, forKey: "directUSBInput")
            if directUSBInput { dictationOnly = true }
            reconnect()
        }
    }
    var usesDirectUSBInput: Bool { preference == .usb && directUSBInput && dictationOnly }

    var transmitter: String {
        didSet {
            guard transmitter != oldValue else { return }
            defaults.set(transmitter, forKey: "transmitter")
            reconnect()
        }
    }
    @ObservationIgnored var selectorVisible: () -> Bool = { true }
    @ObservationIgnored var displayBeat: (Beat?) -> Void = { _ in }
    var beatTint: BeatTint {
        didSet { defaults.set(beatTint.rgb, forKey: "beatTint") }
    }
    var quickStart: Bool {
        didSet {
            guard oldValue != quickStart else { return }
            defaults.set(quickStart, forKey: "quickStart")
            modeChanged()
        }
    }
    @ObservationIgnored private let t3AutoSend = T3AutoSend()
    var sendAfterT3Dictation: Bool {
        didSet {
            defaults.set(sendAfterT3Dictation, forKey: "sendAfterT3Dictation")
            t3AutoSend.cancel()
        }
    }
    var dictationOnly: Bool {
        didSet {
            guard oldValue != dictationOnly else { return }
            defaults.set(dictationOnly, forKey: "dictationOnly")
            if !dictationOnly { directUSBInput = false }
            modeChanged()
            if requiresCalibration { guideCalibration() }
        }
    }
    var visibleActions: [TapAction] { dictationOnly ? [.dictate] : order.actions }
    private(set) var practiceListening = false
    private func modeChanged() {
        t3AutoSend.cancel()
        cancelCalibration()
        practiceListening = false
        result = nil
        input.reset(pace)
    }

    var order: BeatOrder {
        didSet {
            guard order != oldValue else { return }
            cancelCalibration()
            result = nil
            input.setOrder(order)
            defaults.set(order.stored, forKey: "beatOrder")
        }
    }
    var pace: Pace {
        didSet {
            defaults.set(pace.rawValue, forKey: "pace")
            input.reset(pace)
            loadCalibration()
        }
    }
    var paused: Bool = false {
        didSet {
            defaults.set(paused, forKey: "paused")
            update.setPaused(paused)
            if paused { stopDevices() } else { refresh() }
        }
    }
    private(set) var bindings: Bindings
    private(set) var radioState: Bluetooth.State = .off
    private(set) var transmitters: [Bluetooth.Transmitter] = []
    private(set) var deviceName = "DJI Mic Mini 2"
    private(set) var usbState: USB.State = .off
    private(set) var usbInventory: USB.Inventory = .missing
    var usbAttached: Bool { usbInventory.attached }
    private(set) var audio = AudioRoutes.Snapshot()
    private(set) var bluetoothAccess = false
    private(set) var usbAccess = false
    private(set) var link: Link?
    private(set) var audioError: Int32?
    private(set) var loginEnabled = false
    struct Notice: Identifiable {
        let title: String
        let detail: String
        var id: String { title }
    }
    var notice: Notice?
    @ObservationIgnored weak var menuWindow: NSWindow?
    @ObservationIgnored weak var settingsWindow: NSWindow?
    var menuVisible: Bool { menuWindow?.isVisible == true }
    func menuChanged() {
        cancelCalibration()
        input.cancel()
    }
    private(set) var calibration: Calibration?
    private(set) var calibratedDelay: Int?
    @ObservationIgnored private var profile: CalibrationProfile?
    @ObservationIgnored private var profileDevice: String?
    var canCalibrate: Bool { !dictationOnly && practicing && link == .bluetooth && !paused && !suspended && !update.installing }

    // A background connection alone must never take focus. The first clean
    // wake can open settings, but cannot also count as a calibration sample.
    @ObservationIgnored var openCalibration: () -> Void = {}

    func guideCalibration(onWake: Bool = false) {
        guard requiresCalibration, let profile, calibration == nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.requiresCalibration, self.profile == profile,
                  self.calibration == nil, !self.paused, !self.suspended, !self.update.installing,
                  !self.menuVisible, !self.showingGuide, !self.reloadingAudio, !self.dictation.active, self.editing == nil, self.notice == nil,
                  self.profileDevice == self.bluetooth.liveTransmitter else { return }
            if onWake {
                guard !self.practicing, self.taps == 1 else { return }
                if self.settingsWindow?.isKeyWindow != true { self.openCalibration() }
            }
            guard self.settingsWindow?.isKeyWindow == true else { return }
            self.startGuidedCalibration()
        }
    }

    func startGuidedCalibration() {
        guard requiresCalibration, calibration == nil, !paused, !suspended, !update.installing,
              profile != nil, !showingGuide, editing == nil else { return }
        section = .practice
        if !practicing { practicing = true }
        beginCalibration()
    }

    private func loadCalibration() {
        cancelCalibration()
        profile = profileDevice.map { CalibrationProfile(transmitter: $0, pace: pace, defaults: defaults) }
        calibratedDelay = profile?.load(defaults)
        input.setBluetoothDelay(calibratedDelay ?? BeatTiming.defaultDelay)
        if requiresCalibration { guideCalibration() }
    }

    func beginCalibration() {
        guard canCalibrate, profile != nil, !lifecycleActive || profileDevice == bluetooth.liveTransmitter else { return }
        cancelCalibration()
        input.reset(pace, changedDevice: true)
        result = nil
        calibration = Calibration(pace: pace, order: order) { [weak settingsWindow] in
            guard let window = settingsWindow else { return false }
            return window.isKeyWindow && window.isVisible && !window.isMiniaturized
                && window.occlusionState.contains(.visible)
        }
    }

    func cancelCalibration() {
        guard let calibration else { return }
        calibration.stop()
        self.calibration = nil
        input.reset(pace, changedDevice: true)
    }

    func applyCalibration() {
        guard canCalibrate, let delay = calibration?.approvedDelay,
              profileDevice == bluetooth.liveTransmitter else { return }
        profile?.save(delay, in: defaults)
        loadCalibration()
    }

    func resetCalibration() {
        guard canCalibrate, profileDevice == bluetooth.liveTransmitter else { return }
        profile?.save(nil, in: defaults)
        loadCalibration()
    }

    var practicing = false {
        didSet {
            cancelCalibration()
            practiceListening = false
            input.practicing = practicing
            result = nil
            updateMeter()
        }
    }
    var taps = 0
    var result: TapAction?
    private(set) var reloadingAudio = false
    var canReloadAudio: Bool {
        audio.component.canReload && !reloadingAudio && !suspended && !update.installing &&
            !dictation.active && !showingGuide && !input.isPending && calibration == nil
    }

    func reloadAudio() {
        guard canReloadAudio, section == .device, settingsVisible else { return }
        refresh(force: true)
        guard canReloadAudio else { return }
        reloadingAudio = true
        input.reset(pace, changedDevice: true)
        Task {
            defer {
                reloadingAudio = false
                input.reset(pace, changedDevice: true)
                guideCalibration()
            }
            let title = localized("重启系统音频")
            let result = await AudioReload.request(prompt: localized("重新加载虚拟麦克风。所有应用的声音会短暂中断。"))
            switch result {
            case .busy:
                notice = Notice(title: title, detail: localized("无法确认音频空闲。请先停止播放、通话和录音，再重试。"))
                return
            case .cancelled: return
            case .requested:
                for _ in 0..<12 {
                    try? await Task.sleep(for: .milliseconds(500))
                    guard lifecycleActive, !suspended else { return }
                    refresh()
                    if audio.inputReady { return }
                }
            case .failed: break
            }
            refresh(force: true)
            if !audio.inputReady {
                notice = Notice(title: title, detail: localized("未能确认新驱动已加载。请在方便时重启 Mac。"))
            }
        }
    }

    let dictation = DictationCheck()

    private var closeWhenStopped = false

    func canCloseSettings() -> Bool {
        guard dictation.active, dictation.automatic else { return true }
        closeWhenStopped = true
        dictation.requestStop()
        return false
    }

    func testDictation() {
        guard !dictation.active, !reloadingAudio, !suspended, settingsVisible, section == .device,
              settingsWindow?.isKeyWindow == true, !update.installing, !showingGuide, !menuVisible else { return }
        input.reset(pace, changedDevice: true)
        refresh(force: true)
        closeWhenStopped = false
        dictation.start(self) { [weak self] in
            guard let self else { return }
            self.input.reset(self.pace, changedDevice: true)
            if self.closeWhenStopped && self.dictation.stopped { self.settingsWindow?.close() }
            self.closeWhenStopped = false
        }
    }

    let meter = SignalMeter()
    private(set) var codex: CodexStatus = .unavailable
    private var settingsVisible = false
    private var metersVisible: Bool { settingsVisible && (section == .device || practicing) }
    func setSettingsVisible(_ visible: Bool) {
        if !visible { dictation.leaveTest() }
        settingsVisible = visible
        updateMeter()
    }

    private func updateMeter() {
        writer.showMeter(metersVisible)
        if !metersVisible { meter.clear() }
        refreshCodex()
    }

    func refreshCodex(onAppearance: Bool = false) {
        guard onAppearance || (settingsVisible && section == .device) else { return }
        codex = .inspect(audio)
    }
    var resultIndex = 0
    var editing: TapAction? { didSet { input.cancel() } }
    var shortcutIssue: String?
    var section: Section {
        didSet {
            guard section != oldValue else { return }
            if section != .device { stopAccessCheck() }
            dictation.leaveTest()
            dictation.dismiss()
            cancelSetup()
            defaults.set(section.rawValue, forKey: "lastPane")
            editing = nil
            shortcutIssue = nil
            practicing = section == .practice
        }
    }
    // These raw values are also stored by earlier releases. Only translate the title.
    enum Section: String, CaseIterable {
        case device = "设备", shortcuts = "快捷键", practice = "试按"
        var title: String { localizedKey(rawValue) }
    }

    init(defaults: UserDefaults = .standard, input: Interaction = Interaction()) {
        self.input = input
        self.defaults = defaults
        // Upgrades must never silently exchange Undo and Send. Persist the
        // initial choice before other settings make a fresh install look old.
        let existing = ["beatCalibrationSalt", "lastPane", "pace", "paused", "link", "shortcuts", "releaseLastAttempt"]
            .contains { defaults.object(forKey: $0) != nil }
        let initial = BeatOrder.restored(defaults.array(forKey: "beatOrder") as? [Int], upgrading: existing)
        quickStart = defaults.bool(forKey: "quickStart")
        sendAfterT3Dictation = defaults.bool(forKey: "sendAfterT3Dictation")
        dictationOnly = defaults.bool(forKey: "dictationOnly")
        directUSBInput = defaults.bool(forKey: "directUSBInput")
        order = initial
        defaults.set(initial.stored, forKey: "beatOrder")
        input.setOrder(initial)
        update = SoftwareUpdate(defaults: defaults)
        section = Section(rawValue: defaults.string(forKey: "lastPane") ?? "") ?? .device
        preference = Preference(rawValue: defaults.string(forKey: "link") ?? "") ?? .automatic
        transmitter = defaults.string(forKey: "transmitter") ?? ""
        beatTint = BeatTint(rgb: defaults.object(forKey: "beatTint") as? Int ?? BeatTint.standard.rgb)
        pace = Pace.restored(defaults.integer(forKey: "pace"))
        paused = defaults.bool(forKey: "paused")
        if let data = defaults.data(forKey: "shortcuts"),
            let decoded = try? JSONDecoder().decode([TapAction: Shortcut].self, from: data)
        {
            bindings = Bindings(decoded)
        } else {
            bindings = Bindings()
        }
    }

    var hasAudioPath: Bool {
        if usesDirectUSBInput {
            return link == .usb && usbAttached && audio.receiver != nil
        }
        guard audioError == nil, audio.inputReady else { return false }
        switch link {
        case .bluetooth: return audio.bluetoothAvailable
        case .usb:
            return microphoneAllowed && audio.receiver != nil && (!audio.virtualRunning || stream != nil)
        case nil: return false
        }
    }

    var ready: Bool { controlsEnabled && hasAudioPath && Focus.canSendToFrontmost }
    var canPresentSelector: Bool {
        !suspended && !menuVisible && !showingGuide && !reloadingAudio && !dictation.active && editing == nil && calibration == nil
            && (practicing || controlsEnabled)
    }

    /// Connection status stays separate from permissions and audio readiness.
    var bluetoothStatus: String {
        if paused { return localized("已暂停") }
        if !bluetoothAccess { return localized("未授权") }
        if audio.hfpRunning && radioState != .live { return localized("音频占用中") }
        switch radioState {
        case .needsAccess: return localized("未授权")
        case .poweredOff: return localized("蓝牙已关闭")
        case .ambiguous: return localized("请选择发射器")
        case .connecting: return localized("连接中…")
        case .recovering: return localized("等待按键数据")
        case .retrying: return localized("重连中…")
        case .busy: return localized("音频占用中")
        case .unsupported: return localized("不支持此通道")
        case .live: return localized("已连接")
        default: return localized("未连接")
        }
    }

    var status: String {
        if paused { return localized("已暂停") }
        if requiresCalibration { return localized("需要校准") }
        if let link { return link == .usb ? localized("USB 已连接") : localized("蓝牙已连接") }
        if preference != .bluetooth {
            switch usbInventory {
            case .multiple: return localized("多个 USB 接收器")
            case .single(location: nil): return localized("请检查 USB 连接")
            default: break
            }
        }
        if preference == .usb || (usbAttached && preference != .bluetooth) {
            if usbState == .busy { return localized("USB 被占用") }
            if usbState == .needsAccess { return localized("USB 未授权") }
            if usbAttached { return localized("USB 连接中") }
            return localized("USB 未连接")
        }
        if !bluetoothAccess { return localized("蓝牙未授权") }
        return bluetoothStatus
    }

    // The HAL device has one system-wide name, independent of app language.
    var deviceNameHint: String { localized("系统设备名称：\(VM_DEVICE_NAME)") }

    func codexHint(spoken: Bool = false) -> String {
        let shortcut = bindings[.dictate]
        let keys = spoken ? shortcut.spoken : shortcut.keycaps.joined()
        return localized("在「语音」中选择「\(VM_DEVICE_NAME)」，将全局听写的「单击快捷键」设为 \(keys)。")
    }

    var calibrationLabel: String {
        if dictationOnly { return localized("无需校准") }
        if calibration != nil { return localized("校准中") }
        if link != .bluetooth { return "—" }
        guard let calibratedDelay else { return localized("需要校准") }
        return localized("已校准") + " · \(calibratedDelay) ms"
    }

    // When idle, show the exact name to select in the dictation client.
    // Keep process and HAL details in Diagnostics.
    var microphoneLabel: String {
        if reloadingAudio { return localized("正在重新加载…") }
        if audio.inputReady && audio.runningKnown && !audio.virtualRunning { return VM_DEVICE_NAME }
        return streamLabel
    }

    var streamLabel: String {
        audio.inputLabel(route: stream, paused: paused, receiving: metersVisible ? meter.level != nil : nil)
    }

    var usbConnectionIssue: String? {
        switch usbInventory {
        case .multiple: localized("请只接入一个 USB 接收器。")
        case .single(location: nil): localized("请检查接收器与 USB 数据线。")
        default: nil
        }
    }

    var playbackWarning: String? {
        guard !paused, preference != .usb, link != .usb else { return nil }
        switch audio.playbackRisk {
        case .none: return nil
        case .output: return localized("DJI 正用作声音输出，可能中断按键。请改用扬声器或耳机。")
        case .effects: return localized("提示音正通过 DJI 播放，可能中断按键。请改用扬声器或耳机。")
        case .both: return localized("声音和提示音都通过 DJI 播放，可能中断按键。请改用扬声器或耳机。")
        }
    }

    var hint: String? {
        if paused { return nil }
        if let audioError { return localized("音频传输暂时中断（\(String(audioError))），将自动重试。") }
        if link == .usb, audio.receiver == nil { return localized("请检查接收器与 USB 数据线。") }
        if requiresCalibration { return localized("完成蓝牙校准后，才能用配对键发送快捷键。") }
        if link == .bluetooth && audio.hfpRunning {
            return localized("按键已连接。蓝牙麦克风被占用，空闲后自动恢复音频。")
        }
        if link != nil { return nil }
        if preference != .bluetooth, let usbConnectionIssue { return usbConnectionIssue }
        if usbState == .needsAccess { return localized("允许输入监控，以便通过 USB 识别发射器上的配对键。") }
        if usbState == .busy { return localized("接收器按键暂时不可用，稍后自动重试。") }
        if preference == .usb { return localized("用数据线将接收器接入这台 Mac。") }
        if audio.hfpRunning { return localized("其他应用正在使用 DJI 蓝牙通话音频，空闲后自动重连。") }
        if !bluetoothAccess { return localized("允许蓝牙访问，以连接 DJI Mic Mini。") }
        switch radioState {
        case .ambiguous: return localized("选择一枚发射器，或只保留一枚连接后重新启动监听。")
        case .poweredOff: return localized("打开系统蓝牙后会自动重连。")
        case .connecting, .recovering: return localized("正在确认发射器的配对键数据。")
        case .retrying: return localized("请保持发射器开机，稍后会自动重连。")
        case .unsupported: return localized("未找到兼容的 DJI Mic Mini / Mini 2 标准串口（通道 12）。")
        default: return localized("长按配对键约 2 秒，在系统蓝牙设置中连接发射器。")
        }
    }

    var audioHint: String {
        switch audio.component {
        case .missing, .damaged, .mismatch:
            return localized("请按修复说明重新安装与当前版本配套的音频组件。")
        case .unloaded, .stale:
            return localized("音频空闲时可重启音频以加载虚拟麦克风，或稍后重启 Mac。")
        case .unavailable:
            return localized("当前组件无法接收声音。请先重新检查，若仍不可用，请查看修复说明。")
        case .ready: break
        }
        if paused && audio.inputReady {
            return localized("暂停期间虚拟麦克风保持静音。启动监听后，在听写应用中选择「\(VM_DEVICE_NAME)」。")
        }
        if preference != .bluetooth, usbAttached, !microphoneAllowed {
            return localized("USB 转接需允许麦克风访问。仅在虚拟麦克风被使用时读取已识别的 DJI 接收器。")
        }
        if audio.virtualRunning && stream == nil {
            return localized("当前没有可用音源，虚拟麦克风保持静音。恢复连接后自动继续。")
        }
        return localized("只在听写应用中选择此输入。按需传输声音，不改系统输入和输出。")
    }

    func configureCodex() {
        guard !dictation.active, section == .device, audio.inputReady, !suspended, !showingGuide, !update.installing else { return }
        input.cancel()
        let window = CodexSetup(shortcut: bindings[.dictate]) { [weak self] in
            guard let self else { return }
            self.guide = nil
            // Discard any button sequence that started while configuring.
            self.input.reset(self.pace, changedDevice: true)
        }
        guide = window
        window.show()
    }

    func cancelSetup() { guide?.close() }
    func refreshGuideLanguage() { guide?.render() }

    func prepareControls() {
        input.reset(pace)
        input.directDictation = { [weak self] in
            guard let self else { return nil }
            if self.dictationOnly { return .toggle }
            guard self.quickStart, self.canPresentSelector else { return nil }
            if self.practicing { return self.practiceListening ? nil : .toggle }
            guard self.ready, uptimeMS() >= self.quickStartAfter, let device = self.audio.virtualID,
                  let client = DictationSample.idleClient(self.audio) else { return nil }
            return .start(client: client, device: device)
        }
        input.canSend = { [weak self] in
            guard let self else { return false }
            return !self.reloadingAudio && !self.dictation.active && self.ready && !self.practicing && !self.menuVisible && self.editing == nil && !self.showingGuide
        }
        input.selectorVisible = { [weak self] in self?.selectorVisible() == true }
        input.onBeat = { [weak self] beat in
            guard let self else { return }
            self.displayBeat(self.canPresentSelector ? beat : nil)
        }
        input.onProgress = { [weak self] count in
            guard let self, self.taps != count else { return }
            self.taps = count
            if count == 1 && !self.practicing { self.guideCalibration(onWake: true) }
            if count > 0 { self.result = nil }
        }
        input.onResult = { [weak self] gesture, focus in
            guard let self else { return }
            guard !self.dictationOnly || gesture == .dictate else { return }
            if self.practicing {
                if gesture == .dictate { self.practiceListening.toggle() }
                self.result = gesture
                self.resultIndex += 1
            } else if self.canPresentSelector {
                if !self.hasAudioPath {
                    self.lastDelivery = .audio
                } else if NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() {
                    self.lastDelivery = .settings
                } else if !Focus.canSendToFrontmost {
                    self.lastDelivery = .denied
                } else {
                    let target = focus.flatMap { NSRunningApplication(processIdentifier: $0.pid)?.bundleIdentifier }
                    let shortcut = self.bindings.shortcut(for: gesture, bundleID: target)
                    if let focus, gesture == .dictate, target == Focus.t3ID,
                       self.dictationOnly, self.sendAfterT3Dictation,
                       shortcut == Shortcut(2, [.maskCommand, .maskShift]) {
                        self.lastDelivery = self.t3AutoSend.toggle(focus, shortcut: shortcut) { [weak self] in
                            guard let self else { return false }
                            return self.input.canSend() && self.dictationOnly && self.sendAfterT3Dictation
                        }
                    } else {
                        self.t3AutoSend.cancel()
                        self.lastDelivery = focus?.send(shortcut) ?? self.input.blockedReason
                    }
                }
                if self.lastDelivery == .posted {
                    // A toggle can take time to surface. Repeated presses
                    // during that transition must use the normal menu.
                    if gesture == .dictate { self.quickStartAfter = uptimeMS() + 2500 }
                    return
                }
                self.withheld &+= 1
                self.displayBlocked()
            }
        }
    }

    func start() {
        guard !lifecycleActive else { return }
        lifecycleActive = true
        prepareControls()
        update.safeToReplace = { [weak self] in
            guard let self else { return false }
            return !self.reloadingAudio && !self.dictation.active && !self.suspended && !self.input.isPending && self.calibration == nil && self.editing == nil && self.stream == nil
                && !self.showingGuide
        }
        update.start(paused: paused)
        bluetooth.changed = { [weak self] in
            guard let self, !self.refreshing else { return }
            self.sync()
            // Immediately release or reacquire the HID interface on handover.
            DispatchQueue.main.async { [weak self] in self?.refresh() }
        }
        usb.changed = { [weak self] in
            guard let self, !self.refreshing else { return }
            self.sync()
            if self.usbState == .waiting {
                DispatchQueue.main.async { [weak self] in self?.refresh() }
            }
        }
        routes.onChange = { [weak self] in self?.refresh() }
        routes.onRestart = { [weak self] in
            guard let self else { return }
            // Core Audio invalidates device handles, not the RFCOMM button link.
            self.input.cancel()
            self.dictation.interrupt()
            self.audioError = nil
            self.failedRoute = nil
            self.resetStream()
            self.refresh(force: true)
        }
        bluetooth.received = { [weak self] event in
            guard let self, self.link == .bluetooth else { return }
            switch event {
            case .signal(let signal, let arrived):
                guard !self.dictation.active && !self.reloadingAudio else { return }
                if case .discontinuity = signal { self.interruptedReports &+= 1 }
                if let calibration = self.calibration {
                    guard self.canCalibrate, self.profileDevice == self.bluetooth.liveTransmitter else {
                        self.cancelCalibration()
                        return
                    }
                    calibration.receive(signal, arrived: arrived)
                } else {
                    self.input.receive(signal, arrived: arrived)
                }
            case .audioError(let code):
                if self.stream?.source == .bluetooth { self.audioFailed(code) }
            case .stalled:
                self.cancelCalibration()
                self.input.reset(self.pace)
            }
        }
        usb.invalidTime = { [weak self] in
            guard let self, self.link == .usb else { return }
            self.input.reset(self.pace, changedDevice: true)
        }
        usb.edge = { [weak self] down, time in
            if self?.link == .usb && self?.dictation.active == false && self?.reloadingAudio == false { self?.input.usb(down, at: time) }
        }
        let center = NSWorkspace.shared.notificationCenter
        func listen(_ event: NSNotification.Name, _ action: @escaping @MainActor (Hub) -> Void) {
            let token = center.addObserver(forName: event, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { action(self) } }
            }
            observers.append(token)
        }
        for event in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            listen(event) { $0.refreshCodex() }
        }
        listen(NSWorkspace.didActivateApplicationNotification) { hub in
            if NSWorkspace.shared.frontmostApplication?.processIdentifier != getpid() { hub.cancelCalibration() }
            hub.input.cancel()
            guard hub.showingGuide, let front = NSWorkspace.shared.frontmostApplication,
                front.processIdentifier != getpid(), front.bundleIdentifier != CodexSetup.bundleID
            else { return }
            hub.cancelSetup()
        }
        // Locking the console need not put a display to sleep. These
        // notifications complement the workspace sleep and session events.
        for locked in [true, false] {
            let name = Notification.Name(locked ? "com.apple.screenIsLocked" : "com.apple.screenIsUnlocked")
            let token = DistributedNotificationCenter.default().addObserver(forName: name, object: nil, queue: .main)
            {
                [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if locked {
                        self.suspensions.insert(.lock)
                        self.stopDevices()
                    } else {
                        self.suspensions.remove(.lock)
                        if !self.suspended { self.refresh() }
                    }
                }
            }
            lockTokens.append(token)
        }
        let transitions: [(Suspension, Notification.Name, Notification.Name)] = [
            (.system, NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification),
            (.displays, NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification),
            (
                .session, NSWorkspace.sessionDidResignActiveNotification,
                NSWorkspace.sessionDidBecomeActiveNotification
            ),
        ]
        for (reason, sleep, wake) in transitions {
            listen(sleep) { hub in
                hub.suspensions.insert(reason)
                hub.stopDevices()
            }
            listen(wake) { hub in
                hub.suspensions.remove(reason)
                if !hub.suspended { hub.refresh() }
            }
        }
        // A background upgrade can relaunch us after the sleep event.
        if CGDisplayIsAsleep(CGMainDisplayID()) != 0 { suspensions.insert(.displays) }
        refresh()
    }

    func stop() {
        lifecycleActive = false
        stopAccessCheck()
        update.stop()
        ticker?.invalidate()
        ticker = nil
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers.removeAll()
        lockTokens.forEach { DistributedNotificationCenter.default().removeObserver($0) }
        lockTokens.removeAll()
        stopDevices()
        routes.stop()
    }

    private var monitoring: Bool { lifecycleActive && !suspended && !paused && !closingDevices }

    private func scheduleCheck() {
        ticker?.invalidate()
        ticker = nil
        let btObserved = preference == .usb || !bluetoothAccess || bluetooth.watchingConnections
        guard
            let plan = WakePlan.next(
                enabled: monitoring, lastInventory: lastInventory, clientRunning: audio.virtualRunning,
                observing: routes.observingAll && btObserved,
                heartbeat: bluetooth.heartbeat, radioRetry: bluetooth.checkAt,
                usbRetry: usb.checkAt, audioRetry: failedRoute == nil ? nil : retryAudioAt
            )
        else { return }
        let delay = max(0.05, Double(plan.deadline - uptimeMS()) / 1000)
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.monitoring else { return }
                if plan.work == .heartbeat {
                    self.bluetooth.checkHealth()
                    self.scheduleCheck()
                } else {
                    self.refresh()
                }
            }
        }
        timer.tolerance = min(delay * 0.1, 2)
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private func stopDevices() {
        t3AutoSend.cancel()
        dictation.interrupt()
        closingDevices = true
        cancelSetup()
        refreshing = true
        routes.stop()
        input.reset(pace)
        bluetooth.stop()
        usb.stop()
        refreshing = false
        sync()
        closingDevices = false
    }

    func reconnect() {
        guard lifecycleActive else { return }
        audioError = nil
        failedRoute = nil
        stopDevices()
        bluetooth.retry()
        refresh()
    }

    func refresh(force: Bool = false) {
        guard lifecycleActive, !suspended, !refreshing else { return }
        refreshing = true
        lastInventory = uptimeMS()
        routes.update(observeChanges: monitoring, force: force)
        bluetoothAccess = Bluetooth.allowed
        usbAccess = USB.allowed
        let inventory = USB.inventory
        if inventory != usbInventory, link == .usb { input.reset(pace, changedDevice: true) }
        usbInventory = inventory
        microphoneAllowed = ReceiverAudio.allowed
        loginEnabled = SMAppService.mainApp.status == .enabled
        if monitoring {
            if preference != .usb {
                bluetooth.refresh(preferred: transmitter, hfpBusy: routes.state.hfpRunning,
                                  playback: routes.state.headsetPlayback)
            } else {
                bluetooth.stop()
            }
            if preference != .bluetooth && !(bluetooth.state == .live && routes.state.bluetoothAvailable) {
                usb.refresh(usbInventory)
            } else {
                usb.stop()
            }
        }
        refreshing = false
        sync()
    }

    private func sync() {
        guard !refreshing else { return }
        if !routes.state.inputReady { cancelSetup() }
        if (radioState != .retrying && bluetooth.state == .retrying)
            || (usbState != .busy && usb.state == .busy)
        {
            reconnects &+= 1
        }
        radioState = bluetooth.state
        usbState = usb.state
        transmitters = bluetooth.devices
        deviceName = bluetooth.name
        if audio != routes.state {
            if audio.virtualID != routes.state.virtualID || audio.receiver != routes.state.receiver
                || audio.hfpRunning != routes.state.hfpRunning
                || audio.component != routes.state.component || audio.virtualWritable != routes.state.virtualWritable
            {
                input.cancel()
            }
            audio = routes.state
        }
        let usbLive = usbState == .live
        let btLive = radioState == .live && (!usbLive || audio.bluetoothAvailable)
        let next = preference.select(bluetooth: btLive, usb: usbLive)
        setControlLink(next, transmitter: bluetooth.liveTransmitter)
        updateStream()
        refreshCodex()
    }

    @discardableResult
    func setControlLink(_ next: Link?, transmitter: String?) -> Bool {
        let device = next == .bluetooth ? transmitter : nil
        guard link != next || profileDevice != device else { return false }
        t3AutoSend.cancel()
        input.reset(pace, changedDevice: true)
        dictation.leaveTest()
        link = next
        profileDevice = device
        loadCalibration()
        return true
    }

    private func resetStream() {
        guard let old = stream else { return }
        stream = nil
        meter.clear()
        _ = writer.open(nil) { _ in }
        switch old.source {
        case .bluetooth: bluetooth.configureAudio(nil)
        case .usb: receiver.configure(nil, feed: nil)
        }
    }

    private func updateStream() {
        defer { scheduleCheck() }
        var desired = audio.route(
            preference: preference, bluetoothLive: radioState == .live,
            usbAttached: usbAttached, microphoneAllowed: microphoneAllowed,
            enabled: monitoring && !usesDirectUSBInput)
        if let failedRoute {
            if desired == failedRoute && uptimeMS() < retryAudioAt {
                desired = nil
            } else {
                self.failedRoute = nil
                audioError = nil
            }
        }
        guard stream != desired else { return }
        let old = stream
        stream = desired
        meter.clear()
        let feed = writer.open(desired?.device) { [weak self] event in
            guard let self else { return }
            switch event {
            case .level(let value):
                if self.metersVisible { self.meter.update(value) }
                if self.dictation.active && self.stream == desired { self.dictation.wrote(value) }
            case .error(let code): self.audioFailed(code)
            }
        }
        if case .usb = old?.source { receiver.configure(nil, feed: nil) }
        if old?.source == .bluetooth { bluetooth.configureAudio(nil) }
        switch desired?.source {
        case .bluetooth: bluetooth.configureAudio(feed)
        case .usb(let source):
            receiver.configure(source, feed: feed) { [weak self] in self?.audioFailed(-2) }
        case nil: break
        }
    }

    private func audioFailed(_ code: Int32) {
        guard let stream else { return }
        input.cancel()
        audioFailures &+= 1
        failedRoute = stream
        audioError = code
        retryAudioAt = uptimeMS() + 2_000
        updateStream()
    }

    var usesBluetoothTiming: Bool {
        link == .bluetooth || (link == nil && preference != .usb)
    }

    func tap() {
        guard practicing, calibration == nil else { return }
        input.previewTap(bluetooth: usesBluetoothTiming)
    }

    func setLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        } catch {
            notice = Notice(
                title: localized("无法更新登录项"), detail: localized("请将应用移到“应用程序”文件夹，再到系统设置中允许登录时打开。"))
        }
        loginEnabled = SMAppService.mainApp.status == .enabled
    }

    func save(_ shortcut: Shortcut, for gesture: TapAction) {
        guard shortcut.valid else { shortcutIssue = localized("字母或数字请配合修饰键使用。"); return }
        guard bindings.assign(shortcut, to: gesture) else {
            shortcutIssue = localized("另一个动作已使用此快捷键。"); return
        }
        defaults.set(try? JSONEncoder().encode(bindings.stored), forKey: "shortcuts")
        editing = nil
        shortcutIssue = nil
        input.reset(pace)
    }

    func resetBindings() {
        bindings = Bindings()
        defaults.removeObject(forKey: "shortcuts")
        editing = nil
        shortcutIssue = nil
        input.reset(pace)
    }

    @ObservationIgnored private var quickStartAfter = 0
    private(set) var shortcutAccess: Focus.Access = .denied
    @ObservationIgnored private var accessTask: Task<Void, Never>?
    @ObservationIgnored var readAccess: () -> Focus.Access = { Focus.access }

    func checkShortcutAccess() {
        #if DEBUG
            if CommandLine.arguments.contains("--snapshots") { return }
        #endif
        let access = readAccess()
        if shortcutAccess != access { shortcutAccess = access }
        if access.granted { stopAccessCheck() }
    }

    func stopAccessCheck() {
        accessTask?.cancel()
        accessTask = nil
    }

    func requestT3Access() {
        input.cancel()
        _ = Focus.t3Access(prompt: true)
        checkShortcutAccess()
        if !shortcutAccess.granted { pollShortcutAccess() }
    }

    // The user stays in System Settings while granting access. Reactivation
    // alone may miss the change. Poll only during this explicit, bounded flow.
    func grantShortcutAccess(requestPost: () -> Bool = { CGRequestPostEventAccess() },
                             open: (URL) -> Bool = { NSWorkspace.shared.open($0) }) {
        input.cancel()
        checkShortcutAccess()
        guard !shortcutAccess.granted else { return }
        // Only the explicit permission button may prompt. Never replay a blocked key.
        if shortcutAccess == .waitingForPost && requestPost() {
            checkShortcutAccess()
            if shortcutAccess.granted { return }
        } else {
            guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"),
                  open(url) else { return }
        }
        pollShortcutAccess()
    }

    private func pollShortcutAccess() {
        stopAccessCheck()
        accessTask = Task { [weak self] in
            for attempt in 0..<75 {
                do { try await Task.sleep(for: .milliseconds(attempt < 25 ? 400 : 1000)) }
                catch { return }
                guard !Task.isCancelled, let self else { return }
                self.checkShortcutAccess()
                if self.shortcutAccess.granted { return }
            }
            self?.accessTask = nil
        }
    }

    func grantBluetooth() {
        if CBManager.authorization == .notDetermined {
            bluetooth.requestAccess()
        } else {
            settings("com.apple.preference.security?Privacy_Bluetooth")
        }
    }

    func grantUSB() {
        if USB.needsPrompt {
            USB.request()
        } else {
            settings("com.apple.preference.security?Privacy_ListenEvent")
        }
    }

    func grantMicrophone() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            Task {
                _ = await AVCaptureDevice.requestAccess(for: .audio)
                refresh()
            }
        } else {
            settings("com.apple.preference.security?Privacy_Microphone")
        }
    }

    var diagnosticSummary: String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let shortcutAccess = controlsEnabled ? (Focus.canSendToFrontmost ? "yes" : "no") : "inactive"
        let permissions = [shortcutAccess] + [bluetoothAccess, usbAccess, microphoneAllowed].map { $0 ? "yes" : "no" }
        return [
            "Version \(update.current) · macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)",
            "Link \(paused ? "paused" : (link?.rawValue ?? "offline")) · DJI playback route \(audio.playbackRisk.rawValue)",
            "Input \(streamLabel) · loaded \(audio.driverVersion ?? "-") · expected \(VM_DRIVER_VERSION)",
            "Calibration \(calibrationLabel) · last shortcut \(lastDelivery.rawValue) · blocked \(withheld)",
            "PostEvent/Bluetooth/HID/USB audio " + permissions.joined(separator: "/"),
            "Retries \(reconnects) · signal gaps \(interruptedReports) · audio errors \(audioFailures)" + dictation.summary,
        ].joined(separator: "\n")
    }

    func copyDiagnostics() {
        let board = NSPasteboard.general
        board.prepareForNewContents(with: .currentHostOnly)
        board.setString(diagnosticSummary, forType: .string)
    }

    #if DEBUG
        // Documentation only. No device connection, saved profile or shortcuts.
        func previewCalibration() {
            setControlLink(.bluetooth, transmitter: "preview")
            final class Clock { var value = 0 }
            let clock = Clock()
            let session = Calibration(pace: pace, order: order, now: { clock.value }, windowVisible: { true })
            let wake = uptimeMS() - 530
            for index in -16...3 {
                clock.value = wake + index * Clicks.reportMS
                session.receive(.button(pressed: index == 0, milliseconds: clock.value), arrived: clock.value)
            }
            calibration = session
        }

        // Documentation fixture only. A developer may be running a different HAL.
        func previewDevice(playbackRisk: AudioRoutes.PlaybackRisk = .none) {
            audio = .init(virtualID: 1, virtualWritable: true, driverVersion: VM_DRIVER_VERSION,
                          playbackRisk: playbackRisk, component: .ready)
            codex = .running
        }

    #endif

    func settings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:" + pane) { NSWorkspace.shared.open(url) }
    }
}
