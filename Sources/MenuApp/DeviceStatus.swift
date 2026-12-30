import AppKit
import CoreAudio
import Observation
import RemoteCore
import SwiftUI

enum DeliveryStatus: String {
    case none = "尚未尝试"
    case posted = "已发出按键"
    case denied = "系统未允许发键"
    case settings = "设置窗口在前台"
    case audio = "音频链路不可用"
    case secure = "安全输入已开启"
    case expired = "按键已过期"
    case activity = "检测到键鼠操作"
    case window = "无法确认原窗口"

    var message: String {
        switch self {
        case .denied: localized("需要授权")
        case .settings: localized("请切回输入框")
        case .audio: localized("音频未就绪")
        case .secure: localized("安全输入已开启")
        case .expired: localized("按键已过期")
        case .activity: localized("检测到键鼠操作")
        case .window: localized("无法确认原窗口")
        case .none, .posted: localized("未发送")
        }
    }
}

enum CodexStatus: String {
    case unavailable = "未找到"
    case closed = "未运行"
    case running = "运行中"
    case reading = "正在使用虚拟麦克风"

    // Positive evidence only. A bundled helper can own the stream independently.
    // Never infer dictation, settings or transcripts from process presence.
    static func inspect(_ audio: AudioRoutes.Snapshot) -> Self {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: CodexSetup.bundleID)
            .filter { !$0.isTerminated }
        guard !apps.isEmpty else {
            return NSWorkspace.shared.urlForApplication(withBundleIdentifier: CodexSetup.bundleID) == nil
                ? .unavailable : .closed
        }
        guard audio.virtualRunning, let id = audio.virtualID else { return .running }
        return apps.contains { CodexInput.inspect($0, device: id) == .virtual } ? .reading : .running
    }
}

/// Electron may move capture into a child that isn't an NSRunningApplication.
/// Only query the selected app and its own bundled helpers, never the system client list.
enum CodexInput {
    case idle, virtual, other, ambiguous

    static func inspect(_ app: NSRunningApplication, device: AudioDeviceID) -> Self {
        let pid = app.processIdentifier
        guard pid > 0, !app.isTerminated else { return .ambiguous }
        var result = input(pid, device)
        guard let root = app.bundleURL?.path else { return result }
        var children = [pid_t](repeating: 0, count: 128)
        let count = proc_listchildpids(pid, &children, Int32(children.count * MemoryLayout<pid_t>.stride))
        var buffer = [CChar](repeating: 0, count: 4096)
        for child in children.prefix(max(0, Int(count))) where child > 0 {
            let length = proc_pidpath(child, &buffer, UInt32(buffer.count))
            guard length > 0, String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) },
                as: UTF8.self).hasPrefix(root + "/Contents/") else { continue }
            let current = input(child, device)
            guard current != .idle else { continue }
            if result != .idle && result != current { return .ambiguous }
            result = current
        }
        return result
    }

    private static func input(_ pid: pid_t, _ device: AudioDeviceID) -> Self {
        guard let process = try? AudioHardwareSystem.shared.process(for: pid),
              (try? process.isRunningInput) == true else { return .idle }
        var key = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyDevices,
                                             mScope: kAudioObjectPropertyScopeInput,
                                             mElement: kAudioObjectPropertyElementMain)
        var bytes: UInt32 = 0
        var id = AudioDeviceID(0)
        guard AudioObjectGetPropertyDataSize(process.id, &key, 0, nil, &bytes) == noErr, bytes == 4,
              AudioObjectGetPropertyData(process.id, &key, 0, nil, &bytes, &id) == noErr, bytes == 4,
              id != 0 else { return .ambiguous }
        return id == device ? .virtual : .other
    }
}

extension AudioRoutes.Snapshot {
    @MainActor func inputLabel(route: AudioRoute?, paused: Bool, receiving: Bool?) -> String {
        guard inputReady else { return localizedKey(component == .ready ? InputComponent.unavailable.rawValue : component.rawValue) }
        guard runningKnown else { return localized("读取状态未知") }
        guard virtualRunning else { return localized("当前未使用") }
        guard !paused, let route, route.device == virtualID else { return localized("读取中 · 静音") }
        if receiving == false { return localized("读取中 · 等待音频") }
        switch route.source {
        case .bluetooth: return localized("蓝牙输入中")
        case .usb: return localized("USB 输入中")
        }
    }
}

/// Values come from successful writes only. A missing packet is not a zero sample.
@Observable final class SignalMeter {
    private(set) var level: Float?
    @ObservationIgnored private var lastSample = 0
    @ObservationIgnored private var expiry: Task<Void, Never>?

    func update(_ value: Float) {
        guard value.isFinite else { clear(); return }
        level = max(0, min(value, 1))
        lastSample = uptimeMS()
        guard expiry == nil else { return }
        expiry = Task { [weak self] in
            while let last = self?.lastSample {
                let remaining = last + 350 - uptimeMS()
                guard remaining > 0 else { self?.clear(); return }
                do { try await Task.sleep(for: .milliseconds(remaining)) } catch { return }
                guard !Task.isCancelled else { return }
            }
        }
    }

    func clear() {
        expiry?.cancel()
        expiry = nil
        level = nil
    }

    var decibels: String {
        guard let level else { return "—" }
        return level == 0 ? "≤ −60 dBFS" : "\(Int((level * 60 - 60).rounded())) dBFS"
    }
}

struct Diagnostics: View {
    let hub: Hub
    private var permission: String {
        switch hub.shortcutAccess {
        case .allowed: localized("已允许")
        case .t3Only: "T3 Code · " + localized("已允许")
        case .waitingForPost: localized("发键尚未就绪")
        case .denied: localized("未授权")
        }
    }
    @ViewState private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(localized("诊断")).font(.headline)
            Group {
                LabeledContent(localized("按键来源"), value: hub.link == .bluetooth ? "Bluetooth" : hub.link == .usb ? "USB" : "—")
                LabeledContent(localized("蓝牙校准"), value: hub.calibrationLabel)
                LabeledContent(localized("最近一次确认"), value: localizedKey(hub.lastDelivery.rawValue))
                LabeledContent(localized("系统发键权限"), value: permission)
                Divider()
                LabeledContent("Codex", value: localizedKey(hub.codex.rawValue))
                LabeledContent(localized("已加载驱动"), value: hub.audio.driverVersion ?? "—")
                LabeledContent(localized("虚拟麦克风"), value: hub.streamLabel)
                LabeledContent(localized("输出电平"), value: hub.meter.decibels)
                if hub.link != nil {
                    LabeledContent(localized("发射器电量"), value: localized("当前通道未提供"))
                }
                Divider()
                LabeledContent(localized("重连次数"), value: String(hub.reconnects))
                LabeledContent(localized("按键报告中断"), value: String(hub.interruptedReports))
                LabeledContent(localized("音频错误"), value: String(hub.audioFailures))
            }
            .font(.callout)
            if hub.shortcutAccess == .denied {
                Text(localized("试按和唤醒不受影响。要发送快捷键，请在「系统设置 → 隐私与安全性 → 辅助功能」中允许此应用。"))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button(localized("重新检查")) { refresh() }
                if hub.link != nil || hub.radioState == .retrying {
                    Button(localized("重新连接")) { hub.reconnect(); refresh() }
                }
                Spacer()
                Button { hub.copyDiagnostics(); copied = true } label: {
                    Text(copied ? localized("已复制") : localized("复制诊断信息"))
                }
            }
        }
        .labeledContentStyle(.automatic)
        .font(.body)
        .foregroundStyle(.primary)
        .padding(18)
        .frame(width: 368)
        .onAppear { refresh() }
        .environment(\.locale, AppLanguage.shared.locale)
    }

    private func refresh() {
        hub.refresh(force: true)
        hub.checkShortcutAccess()
        copied = false
    }
}
