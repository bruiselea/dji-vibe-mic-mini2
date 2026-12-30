# DJI Mic Mini 2 で試す

Apple Silicon、macOS 26 以降、Swift 6.2 以降と macOS 26 以降の SDK が必要です。初代向けの [Misakago/dji-vibe-mic](https://github.com/Misakago/dji-vibe-mic) をベースに、[Terfno の USB 直接入力](https://github.com/Terfno/dji-vibe-mic-mini2/commit/f62236b900fa44c572319d9b98f0e03d18beb268) を取り込みました。上流の Homebrew コマンドでインストールすると、この変更は入りません。

## まずボタンを確認する

```sh
git clone https://github.com/bruiselea/dji-vibe-mic-mini2.git
cd dji-vibe-mic-mini2
./Scripts/build.sh debug
open build/Products.noindex/PanelPreview.app
```

1. 受信機をケースに入れ、送信機を1台だけ Mac の Bluetooth 設定で接続します。アプリに Bluetooth アクセスを許可し、「デバイス」で待ち受けを開始します。
2. 「ショートカット」で「音声入力のみ」をオンにし、「試し押し」で実物のリンクボタンを短く1回押します。画面上の模擬ボタンと区別してください。試し押し中はキーを送信しません。
3. 反応がなければ、接続したまま `swift Scripts/check-mini2.swift` を実行します。Mac が記憶している標準シリアルポートを表示します。音声やアドレスは出力しません。

**実機での確認範囲**　Mac のペアリング履歴で `DJI Mic Mini 2-XXXXXX` 形式を確認しました。初代の機種名も引き続き認識し、Mini 2S は除外します。標準シリアルポートが1つでチャンネル12の場合だけ接続します。Mini 2 が初代と同じボタン信号と音声データを送るかは未確認です。チャンネル番号だけでは動作を判定できません。

## 音声入力・送信・取り消し

Bluetooth で音声を渡すには、付属の仮想マイクが必要です。試し押しを終了し、プレビュー版を終了してから以下を実行します。インストール先は上流版と共通です。既存の上流版との併用は避けてください。

```sh
./Scripts/build.sh release
./build/Delivery.noindex/Deploy install /Applications "$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
```

アプリにアクセシビリティ権限を許可し、[Codex の設定](../README.ja.md#codex)で入力を dji-vibe-mic、音声入力を ⌃⌥D に合わせます。3操作を使うには「音声入力のみ」をオフにし、「試し押し」で調整します。1回押して離し、音声入力、送信（Return）、取り消し（⌘Z）のうち目的のアイコンが光ったところでもう1回押します。投稿後に上流で操作方法が変わりました。連打は避けてください。

## USB 受信機を使う場合

Mobile RX を接続し、「USB のみ」→「USB マイクを直接使う」をオンにします。入力監視とアクセシビリティを許可し、音声入力アプリで Wireless Mic Rx を選びます。このモードは仮想マイク不要で、音声入力の開始・終了だけを扱います。受信機の USB ID は `2CA3:4011` が対象です。Mini 2 のリンクボタンで HID イベントが発生するかは実機で確認が必要です。
