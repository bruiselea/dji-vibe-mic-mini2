// Read the paired-device cache only. Never open a channel or record audio.
import IOBluetooth

let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []
let devices = paired.filter {
    let name = ($0.name ?? "").lowercased().replacingOccurrences(of: " ", with: "")
    return name == "djimicmini2" || name.hasPrefix("djimicmini2-")
}
if devices.isEmpty { print("Mini 2 のペアリング情報を取得できません。Bluetooth 設定とアクセス権を確認してください。") }
let uuid = IOBluetoothSDPUUID(uuid16: UInt16(kBluetoothSDPUUID16ServiceClassSerialPort.rawValue))!
for (index, device) in devices.enumerated() {
    let connected = device.isConnected()
    print("Mini 2 #\(index + 1)", connected ? "接続中" : "未接続")
    let records = device.services as? [IOBluetoothSDPServiceRecord] ?? []
    let ports = records.filter { $0.hasService(from: [uuid]) }.map { record -> String in
        var port: BluetoothRFCOMMChannelID = 0
        return record.getRFCOMMChannelID(&port) == kIOReturnSuccess ? String(port) : "不明"
    }
    if ports.isEmpty {
        print("キャッシュに標準シリアルポートがありません。接続後にアプリで待ち受けを開始して再確認してください。")
    } else {
        print("SPP:", ports.joined(separator: ", "))
        print(ports == ["12"] ? "対応チャンネルです。アプリの「試し押し」でボタンを確認してください。" : "この構成ではアプリはポートを開きません。")
    }
}
