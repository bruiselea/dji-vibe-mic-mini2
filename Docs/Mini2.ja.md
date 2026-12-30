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

## Bluetooth 実機確認（2026-12-30）

Mini 2 送信機1台と Mac の直接接続で確認しました。標準シリアルポート（SPP）はチャンネル12が1つです。アプリと同じ `Radio` と `VoiceDecoder` を使い、約5秒の測定で920フレームを復号し、欠損補完は0件でした。別の60秒間に状態レポートを543件受信し、同期の途切れは0件でした。リンクボタンの短押し2回（押下の間隔3.63秒）で、それぞれ押下と解放を受信し、アプリと同じ `RadioClicks` が音声入力の切り替えを計2回認識しました。診断中はキーを送信していません。仮想マイク経由の文字起こし、送信、取り消しは未確認です。USB 受信機と Mini 2S はこの測定に含みません。

アプリを終了してから、リポジトリのルートで以下を実行できます。診断ツールは音声をファイルに保存せず、キーも送信しません。接続された Mini 2 が1台だけで、標準シリアルポートがチャンネル12の1つだけの場合に開きます。

- `swift run Mini2Probe` で約5秒間、状態レポートの件数と同期の途切れを確認します。
- `swift run Mini2Probe --audio` では音声もメモリ内で復号してフレーム数とピークを表示します。
- Finder で `Scripts/TestMini2.command` を開くか、`swift run Mini2Probe --buttons` を実行すると最大60秒間待ち受けます。最初の UP 表示後、リンクボタンを2秒以上空けて2回短押しします。DOWN は押下、UP は解放、Dictation toggle recognized は「音声入力のみ」の操作認識を示します。2回認識すると終了します。

## 音声入力・送信・取り消し

Bluetooth で音声を渡すには、付属の仮想マイクが必要です。試し押しを終了し、プレビュー版を終了してから以下を実行します。インストール先は上流版と共通です。既存の上流版との併用は避けてください。

```sh
./Scripts/build.sh release
./build/Delivery.noindex/Deploy install /Applications "$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
```

アプリにアクセシビリティ権限を許可し、[Codex の設定](../README.ja.md#codex)で入力を dji-vibe-mic、音声入力を ⌃⌥D に合わせます。3操作を使うには「音声入力のみ」をオフにし、「試し押し」で調整します。1回押して離し、音声入力、送信（Return）、取り消し（⌘Z）のうち目的のアイコンが光ったところでもう1回押します。投稿後に上流で操作方法が変わりました。連打は避けてください。

## USB 受信機を使う場合

Mobile RX を接続し、「USB のみ」→「USB マイクを直接使う」をオンにします。入力監視とアクセシビリティを許可し、音声入力アプリで Wireless Mic Rx を選びます。このモードは仮想マイク不要で、音声入力の開始・終了だけを扱います。受信機の USB ID は `2CA3:4011` が対象です。Mini 2 のリンクボタンで HID イベントが発生するかは実機で確認が必要です。

## T3 Code で使う（macOS）

T3 Code (Beta) 0.1.18 の標準キーを対象にしています。T3 Code を前面にして入力欄にカーソルを置くと、音声入力の操作で ⇧⌘D を送ります。ほかのアプリでは従来の ⌃⌥D のままです。送信は Return、取り消しは ⌘Z です。マイクアプリの音声入力キーを変更した場合や、⇧⌘D を送信・取り消しに割り当てた場合は自動切り替えを行いません。

1. T3 Code の Settings → Voice で日本語対応のモデル（例：Fun-ASR Nano Multilingual）を選び、Language を Japanese にします。
2. Advanced → Microphone で dji-vibe-mic (Virtual) を最上段に移動し、In use を確認します。仮想マイクはアプリ終了後も一覧に残るため、ほかのマイクを使うときは順位を戻してください。
3. T3 の Dictation shortcut mode は Auto のまま、入力欄で ⇧⌘D を短く押し、話してからもう一度押します。ターミナルにはフォーカスを置かないでください。キーを変更している場合は T3 の composer.dictation を標準に戻すか、マイクアプリ側も同じキーに設定します。
4. マイクアプリにアクセシビリティを許可し、Calibrate でタイミングを調整します。短押しでメニューを表示し、目的のアイコンが光ったら再度押します。Dictation Only の場合は調整不要で、短押しごとに音声入力を切り替えます。

### 鍵マークと「Allow access」が出る場合

「ショートカット」で「音声入力のみ」と「T3 Code で音声入力後に送信」をオンにすると、空の入力欄で短押しして録音開始、もう一度短押しして録音停止、文字起こしが確定してから Return で送信します。T3 の送信キーは Enter にしてください。録音中や文字起こし中にキー入力、クリック、スクロールをした場合や、30 秒以内に確定を確認できない場合は自動送信しません。判定のため T3 の入力欄を一時的に読み取ります。内容は保存しません。

macOS 27.3 以降で T3 Code だけを許可する場合は、Device → Accessibility → **T3 Code…** を押し、dji-vibe-mic が T3 Code を操作するリクエストを確認します。診断画面の Post keystrokes が「T3 Code · Allowed」なら T3 専用の許可が認識されています。入力欄を前面にして試してください。「Set Up Codex」「Test Dictation」は ChatGPT 向けです。

T3 専用の許可では、操作の開始時と送信時に対象を確認し、T3 のプロセスだけにキーを送ります。システム全体への再送はしません。診断の許可表示は送信先で実際に音声入力が始まったことまでは保証しません。ローカルの仮署名ビルドを入れ替えると、Bluetooth と T3 の再許可が必要になることがあります。アプリ別の権限チェックを使うには macOS 27.3 SDK と Swift 6.4.4 以降でビルドしてください。
