import Foundation
import IOBluetooth
import RemoteCore

// No file output, keyboard events or microphone routing. Decode only on request.
final class Probe: NSObject, IOBluetoothRFCOMMChannelDelegate {
    var radio = Radio()
    var bytes = 0
    var frames = 0
    var clicks = RadioClicks()
    var toggles = 0
    var presses = 0
    var down: Bool?
    var closed = false
    let decoder = CommandLine.arguments.contains("--audio") ? VoiceDecoder() : nil
    var peak: Float = 0

    func rfcommChannelClosed(_ channel: IOBluetoothRFCOMMChannel!) { closed = true }
    func rfcommChannelData(_ channel: IOBluetoothRFCOMMChannel!, data pointer: UnsafeMutableRawPointer!, length: Int) {
        guard let pointer, length > 0, length <= 65536 else { return }
        bytes += length
        radio.ingest(Data(bytes: pointer, count: length), audio: { sequence, payload in
            frames += 1
            if let decoder {
                var samples = [Float]()
                decoder.decode(sequence: sequence, payload: payload, into: &samples)
                for sample in samples { peak = max(peak, abs(sample)) }
            }
        }, signal: { signal in
            if clicks.consume(signal, directDictation: true) == .dictate {
                toggles += 1
                print("Dictation toggle recognized (dry run)")
            }
            switch signal {
            case .discontinuity: down = nil
            case .button(let pressed, let time):
                if down != pressed {
                    if down == false && pressed { presses += 1 }
                    print(time, pressed ? "DOWN" : "UP")
                    down = pressed
                }
            }
        })
    }
}

@MainActor func run() -> Int32 {
    let devices = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []).filter {
        guard let name = $0.name else { return false }
        return $0.isConnected() && MiniName.matches(name) && name.lowercased().replacingOccurrences(of: " ", with: "").hasPrefix("djimicmini2")
    }
    guard devices.count == 1, let device = devices.first,
          let uuid = IOBluetoothSDPUUID(uuid16: UInt16(kBluetoothSDPUUID16ServiceClassSerialPort.rawValue)) else {
        print("Connect exactly one Mic Mini 2."); return 1
    }
    let records = device.services as? [IOBluetoothSDPServiceRecord] ?? []
    let ports = records.filter { $0.hasService(from: [uuid]) }.map { record -> UInt8? in
        var port: BluetoothRFCOMMChannelID = 0
        return record.getRFCOMMChannelID(&port) == kIOReturnSuccess ? port : nil
    }
    guard case .open(let id) = Radio.SerialService.select(ports, canRefresh: false) else {
        print("No unique compatible SPP service."); return 1
    }
    let probe = Probe()
    var pending: IOBluetoothRFCOMMChannel?
    let result = device.openRFCOMMChannelSync(&pending, withChannelID: id, delegate: probe)
    guard result == kIOReturnSuccess, let channel = pending else { print("Open failed", result); return 1 }
    defer { _ = channel.setDelegate(nil); _ = channel.close() }
    print("Connected on SPP", id)
    let duration = CommandLine.arguments.contains("--buttons") ? 60 : 5
    for _ in 0..<duration {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1))
        print("bytes", probe.bytes, "frames", probe.frames, "reports", probe.radio.validReports, "gaps", probe.radio.interruptions, "presses", probe.presses)
        if probe.closed || (probe.toggles >= 2) { break }
    }
    if let decoder = probe.decoder { print("Decoded", decoder.decoded, "concealed", decoder.concealed, "peak", probe.peak) }
    guard probe.radio.validReports > 0 else { return 1 }
    if CommandLine.arguments.contains("--audio") && (probe.decoder?.decoded ?? 0) == 0 { return 1 }
    if CommandLine.arguments.contains("--buttons") {
        print("Recognized toggles", probe.toggles)
        if probe.toggles < 2 { return 1 }
    }
    return 0
}
exit(run())
