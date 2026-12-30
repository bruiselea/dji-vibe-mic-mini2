# dji-vibe-mic-mini2

**[Mini 2 fork setup (Japanese)](Docs/Mini2.ja.md)** · Experimental Bluetooth discovery and direct USB input. Bluetooth link-button presses and audio decoding verified on one Mini 2 in a dry run. The Homebrew instructions below install upstream.

---

## dji-vibe-mic (upstream)

<img align="right" width="10%" src="Docs/Icon.png" alt="Black transmitter with a brushed silver DJI plate and a blue status light">

**English** · [简体中文](README.zh-Hans.md) · [日本語](README.ja.md) · [한국어](README.ko.md)

**One button. Three actions. Any app.**

Use the pairing button on a first-generation DJI Mic Mini to dictate in short passages, undo an edit and send from Codex or another text field. The mic captures your voice, your desktop dictation client transcribes it, and the active app handles editing. This menu bar utility connects them.

**Independent open-source project.** No affiliation with or endorsement by DJI, OpenAI or Apple.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/Screenshots/en/Selector-dark.gif">
    <img src="Docs/Screenshots/en/Selector.gif" width="470" alt="Press to wake, press again during Undo to confirm, or let the selector time out to cancel.">
  </picture>
</p>

[Install](#install) · [Pair](#setup) · [Set up Codex](#codex) · [Update or uninstall](#update)

**How to press** · Press once to wake the selector. Release, then press again while your action is highlighted. Wait to cancel.

| Default beat | Shortcut | Action |
| --- | --- | --- |
| Beat 1 | ⌃⌥D | Start or stop dictation. |
| Beat 2 | Return ↩ | Send, insert a line break or confirm, depending on the active app. |
| Beat 3 | ⌘Z | Undo the editor’s last operation. |

The default is **Dictate → Send → Undo**. Choose any order in **Shortcuts → Beat order**. Upgrading keeps your current order. Shortcuts stay with their actions.

**Shortcuts** also offers two optional switches. Both are off by default.

- **Start Dictation with One Press** starts dictation when Codex is running and appears idle. During dictation, shortly after a toggle, or if the state is unclear, press once to open the usual menu. Choose Dictate to stop.
- **Dictation Only** sends just the dictation shortcut by default. Optional T3 auto-send submits the transcript after the second press when you start in an empty composer. Press once to start and once to stop. This takes priority over quick start and hides the menu, Send and Undo. No beat calibration is needed. Avoid rapid double presses in every mode.

**Why drop rapid clicks?** The first-generation DJI Mic Mini firmware can interpret two quick presses of the pairing button as a command to switch to receiver mode. [DJI documents this with a blinking blue LED](https://repair.dji.com/help/content?customId=01700007737&spaceId=17&re=CN&lang=zh-CN&documentType=&paperDocType=ARTICLE). We also saw a Mac with a steady blue connection disconnect and the LED blink green. The Mac cannot intercept this firmware action. Press once, wait for the highlight, then press again. If the LED blinks green, stop and [reconnect](#setup).

**Why calibrate?** You might press during Dictate but the Bluetooth report can reach your Mac on the next beat. Timing varies with the transmitter and the way you press. Calibration estimates that offset from your own selections and applies it in both Practice and everyday use. It cannot change the firmware’s behavior.

[Mac test results](Docs/Verification.md) · [Hardware checklist](Docs/Hardware.md)

## Toggle dictation with DJI Mic Mini 2 and Mobile RX

A local build of this fork can use the USB receiver as the microphone without installing the virtual microphone driver. The connected receiver reported USB ID `2CA3:4011`, an audio input named `Wireless Mic Rx` and HID controls for volume up and down. The events sent by the Mini 2 pairing button still need to be verified.

1. Pair the Mini 2 with Mobile RX and connect the receiver to your Mac via USB-C.
2. Run `./Scripts/build.sh debug` in this fork and open `build/Products.noindex/PanelPreview.app`.
3. In **Device**, select **USB Only** and turn on **Use USB microphone directly**. Grant Input Monitoring and Accessibility permissions.
4. Select `Wireless Mic Rx` in your dictation app. Match its start/stop shortcut to **Shortcuts → Dictate**. The default is ⌃⌥D.
5. In **Practice**, briefly press the pairing button and check that Dictate registers once. Close Settings and return to a text field. Press once to start dictation and again to stop.

<a id="install"></a>
## Install with Homebrew

Use an Apple silicon Mac running macOS 26 or later and [Homebrew](https://brew.sh/) in its standard location.

```sh
brew install --cask misakago/tap/dji-vibe-mic
```

If Homebrew asks whether to trust the cask, check that it names `misakago/tap/dji-vibe-mic` before confirming.

**New Mac?** Apple’s [Command Line Tools](https://developer.apple.com/documentation/xcode/installing-the-command-line-tools/) are enough. Full Xcode is optional. If the tools are missing, run `xcode-select --install`, finish the Apple installer, then run the Homebrew command. If your tools are too old, update them in **System Settings → General → Software Update**. The build needs Swift 6.2+ and the macOS 26 SDK or later.

The [tap](https://github.com/Misakago/homebrew-tap) verifies the SHA256 digest of the tagged source, then builds and signs both components locally as your user.

- `/Applications/dji-vibe-mic.app`
- `/Library/Audio/Plug-Ins/HAL/DictationInput.driver` — the dedicated input named **dji-vibe-mic**.

The first Homebrew install opens **Device** automatically. You can reopen dji-vibe-mic from Finder or Spotlight.

macOS asks for administrator approval to write the audio plug-in. The builds are ad hoc signed and **have not been notarized by Apple**. Leave Gatekeeper enabled and run Homebrew as your regular user. The installer never restarts the audio service. If the virtual mic is waiting to load, see [Repair](#repair).

To migrate a previous local build, stop dictation and use the same install command. The installer checks existing copies, including the one in `~/Applications`, and preserves preferences. If you made other copies, keep just the one in Applications. macOS may ask you to renew permissions after signing.

<a id="setup"></a>
## First use

Choose **Device → Language** to use English, Simplified Chinese, Japanese or Korean, or keep the system default. Select **dji-vibe-mic (Virtual)** in your dictation client. Driver 2.1.2 changes the display name and keeps the same device UID. If the previous name is still listed, restart your Mac when convenient and reopen the client.

**Required for shortcuts** · Choose **Device → Accessibility → Open Settings…** and turn on dji-vibe-mic. If it’s missing, click **+** and select it in Applications. The status updates automatically. Practice and the setup guide do not send shortcuts. If you only want dictation, turn on **Shortcuts → Dictation Only** before pairing and skip steps 2–3.

1. If **Device** shows **Start Listening**, click it. Use one transmitter with its LED on and leave the receiver in its case. Hold the pairing button for about two seconds, connect DJI Mic Mini in macOS Bluetooth settings, then allow Bluetooth access.
2. **Calibrate for the Bluetooth menu.** Return to the app to open **Practice → Calibrate…** automatically. If the app is in the background, press the pairing button once to open the guide. Make six prompted selections. For each one, press and release, then press again near the middle of the highlight. On the last prompt, press once and let the selector disappear. Click **Use This Timing**. Leaving early keeps Bluetooth shortcuts disabled.
3. Check all three actions with the transmitter in **Practice**. You can also click the 3D mic. The first beat starts at 550 ms. Pressing between beats cancels the selection. The selector follows the system appearance. Adjust **Beat length** and **Highlight color** in **Shortcuts**. Each transmitter and beat length has its own local calibration. USB skips Bluetooth calibration.
4. Leave **Practice** and focus a text field. When idle, **Virtual Mic** displays the device name **dji-vibe-mic**. If the name is missing, see [Repair](#repair).

**If the button stops responding after dictation**, check **System Settings → Sound**. Choose speakers or headphones for both output and sound effects. Even a short sound sent to DJI Mic Mini can interrupt button reports. macOS may select it again after reconnection. Keep **dji-vibe-mic (Virtual)** as the dictation input. The app only warns about this conflict and never changes system defaults.

<details>
<summary>Bluetooth calibration preview with simulated button reports</summary>

<p align="center">
  <picture><source media="(prefers-color-scheme: dark)" srcset="Docs/Screenshots/en/Calibration-dark.png"><img src="Docs/Screenshots/en/Calibration.png" width="420" alt="Bluetooth calibration preview with simulated button reports"></picture>
</p>

</details>

<a id="codex"></a>
### Set up Codex

**How the pieces fit together.** Codex uses global dictation in the desktop app. Whether you set it up yourself or with an agent, match the microphone and shortcut below. No API key, extension or `config.toml` change is required.

| Step | What happens | What to check |
| --- | --- | --- |
| Audio | DJI Mic Mini → dji-vibe-mic → dedicated virtual input | Select **dji-vibe-mic (Virtual)** in ChatGPT’s Voice settings only. Keep your usual macOS input. |
| Dictation | Choosing Dictate sends ⌃⌥D once to start or stop global dictation. | Match the single-tap shortcut in both apps. Single-tap refers to one keyboard shortcut. The physical button still wakes, then confirms. |
| Editing | The desktop app inserts the transcript at the cursor. Undo sends ⌘Z and Send presses Return. | Focus the Codex composer first. The editor determines what Undo affects and whether Return sends or inserts a line break. |

Click **Device → Set Up Codex ↗**. The [ChatGPT desktop app that includes Codex](https://help.openai.com/en/articles/20001276-moving-to-the-new-chatgpt-desktop-app) opens its main Settings page. A small, movable guide shows where to go. Choose **Voice** in the sidebar, then follow the two steps below. **View Screenshots** opens the original shortcut screenshot in Chinese offline.

<p align="center">
  <picture><source media="(prefers-color-scheme: dark)" srcset="Docs/Screenshots/en/Guide-dark.png"><img src="Docs/Screenshots/en/Guide.png" width="380" alt="Setup guide showing the virtual microphone and the single-tap shortcut"></picture>
</p>

1. Under **General → Microphone**, select **dji-vibe-mic (Virtual)**. This sets the mic for both dictation and voice chat in ChatGPT. Keep your usual macOS input.
2. Under **Dictation → Global dictation**, set the indented **Single-tap shortcut** to **⌃⌥D** (Control + Option + D). Press once to start and again to stop. Leave **Dictation in ChatGPT** and the hold-to-talk shortcut unchanged.

In dji-vibe-mic, check that **Shortcuts → Dictate** also shows **⌃⌥D**. If you change it, update both settings. Press Esc to cancel shortcut recording. Register the shortcut in just one dictation client.

**Troubleshooting for users and agents.** Start with **Test Dictation**. If necessary, compare with the keyboard test below. No dictation bar? Check the single-tap shortcut and conflicts. No audio? Check the selected mic, microphone permission and virtual input status. If only the physical button fails, check calibration, exit Practice and verify Accessibility access. Use a blank document to avoid submitting a real message.

**Device → Diagnostics…** shows the button source, calibration, last confirmation, keystroke access, loaded driver, signal level and error counts. The meter uses only audio already flowing to the virtual input. A missing battery reading means the current channel does not report a verified value. **Running** only means the Codex desktop app is open. **Using Virtual Mic** requires a matching active input on the app or one of its bundled helper processes.

**Device → Global dictation → Test Dictation** starts real global dictation. Keep the settings window active and gently tap the mic. The three checks look for a new Codex dictation bar, Core Audio confirming that Codex is using **dji-vibe-mic**, and a signal written to that input. They cannot verify the transcript. Your dictation client processes the audio.

The test leaves existing sessions alone. With permission, it can send ⌃⌥D or another Control–Option–letter shortcut. Otherwise, follow the keyboard prompt. Keep Settings in front. After about three seconds, or when you click **Stop Test**, the app checks that the same recording is active before sending the toggle once. It waits for the bar to disappear and Codex to release its input. If the stop is unconfirmed, use the shortcut only if dictation is still active.

If a shortcut is blocked, check **Device → Diagnostics… → Last confirmation**, then **System Settings → Privacy & Security → Accessibility**. Keep the intended text field in front from the first press until confirmation. Blocked actions are never replayed.

<details>
<summary>See the single-tap shortcut in the Chinese interface</summary>

<img src="Docs/Screenshots/Codex/SingleTap.png" width="680" alt="The Single-tap shortcut under Global dictation is set to Control + Option + D">

</details>

### Test dictation

In a blank TextEdit document, press **⌃⌥D**, say a few words and press **⌃⌥D** again. Once the text appears, click the Codex prompt and try the same sequence with the pairing button.

Choose Dictate to start and again to stop. Wait for the text before adding another passage. Choose Undo to correct a mistake. Choose Send only after reviewing the text. The editor controls undo. The app cannot detect when dictation finishes.

<p align="center">
  <picture><source media="(prefers-color-scheme: dark)" srcset="Docs/Screenshots/en/Menu-dark.png"><img src="Docs/Screenshots/en/Menu.png" width="236" alt="Menu bar shortcuts and controls"></picture>
</p>

<table><tr>
<td width="33%" valign="top"><picture><source media="(prefers-color-scheme: dark)" srcset="Docs/Screenshots/en/Device-dark.png"><img src="Docs/Screenshots/en/Device.png" width="320" alt="Device, permissions, dictation input and updates"></picture></td>
<td width="33%" valign="top"><picture><source media="(prefers-color-scheme: dark)" srcset="Docs/Screenshots/en/Shortcuts-dark.png"><img src="Docs/Screenshots/en/Shortcuts.png" width="320" alt="Shortcut mappings, highlight colors and beat length"></picture></td>
<td width="33%" valign="top"><picture><source media="(prefers-color-scheme: dark)" srcset="Docs/Screenshots/en/Practice-dark.png"><img src="Docs/Screenshots/en/Practice.png" width="320" alt="Practice with the 3D transmitter"></picture></td>
</tr></table>

These native screenshots follow your GitHub theme. They show the paused menu, a preview of Device with the virtual input idle and a practice gesture.

## Audio and privacy

- Bluetooth takes priority. While listening is enabled, the app watches the pairing button. It decodes or forwards audio only while a client reads the virtual input. Processing stops when the last client lets go. The input stays silent while paused.
- On Bluetooth loss, the app can fall back to an authorized, matching DJI USB receiver and switch back on reconnection. Otherwise it supplies silence. The transmitter and receiver must already be paired. The app cannot change their pairing.
- Bluetooth access is for the direct connection. Practice and Codex setup work without Accessibility. The guide never reads or clicks ChatGPT controls. Accessibility allows the app to send shortcuts. Codex inserts dictated text. Send and Undo work like pressing Return and ⌘Z on your keyboard. The app checks that the same window is in front before sending. Only T3 auto-send reads the focused T3 editor to check the transcript. It does not save its contents. Return may insert a line break or activate a button, depending on the app. Only USB button events need Input Monitoring. Only USB audio forwarding needs this app’s Microphone permission. The dictation client has its own permissions.
- The app never selects a new default input, output or sound effects device, or falls back to the built-in mic. Any authorized audio client can read the virtual device. Its activity flag is shared across clients and cannot identify dictation.
- The app does not save or upload audio, read the clipboard, or record system keystrokes. Your chosen client handles transcription. Network access is limited to checking for and installing updates. Right-click **Software Update** to copy a local diagnostic summary. Diagnostics are never sent automatically.

Detected packet loss, a change of window, other keyboard or pointer activity, or a device switch cancels a pending gesture. Use one transmitter per receiver because USB HID reports may not distinguish them. See the [protocol notes](Docs/Protocol.md) and [interface review](Docs/Interface.md).

<a id="update"></a>
## Update or uninstall

In **Device → Software Update**, click the version to see release notes. The app automatically checks for stable releases at most once a day and backs off on failures. Check manually at any time. Click **Update** to install through Homebrew once idle. The app reopens with your settings. A healthy, unchanged driver stays in place. If it must change, the app tells you first. For a local build, [migrate to Homebrew](#install).

You can also update from Terminal.

```sh
brew upgrade --cask dji-vibe-mic
```

Stop dictation and choose a different input in the dictation client. Uninstalling removes the app, login item and virtual input, keeping preferences.

```sh
brew uninstall --cask dji-vibe-mic
```

Use `brew uninstall --cask --zap dji-vibe-mic` to remove preferences too. macOS may continue listing the old device until the next restart.

<a id="repair"></a>
## Repair the dictation input

| Status in Device | What to do |
| --- | --- |
| dji-vibe-mic | Check that the client has selected dji-vibe-mic. |
| In use · Silent | Check the pause state, transmitter connection and USB permissions. |
| Not loaded or Reload pending | The plug-in is installed. Stop playback, calls and recordings. Choose **Restart Audio…** and approve the brief interruption to audio in all apps, or restart your Mac later. No reinstall is needed. |
| Missing, Damaged or Version mismatch | Stop dictation, run `brew reinstall --cask misakago/tap/dji-vibe-mic` and click Check Again. |
| Unavailable | Click Check Again. If still unavailable, see [troubleshooting](Docs/Hardware.md). |

## Build from source

Run `./Scripts/build.sh` from the repository root. This builds both components without installing anything system-wide. To install the resulting build, run the following command.

```sh
./build/Delivery.noindex/Deploy install /Applications "$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
```

Remove a source build with `./build/Delivery.noindex/Deploy remove-source /Applications`. Manage Homebrew installations through Homebrew. Building requires neither Blender nor a separate codec download. See [testing and distribution](Docs/Distribution.md).

Run `./Scripts/verify.sh --full` in a Git checkout on your Mac to test the app, driver and installer locally.

## License and credits

Original code is [MIT licensed](LICENSE). The app bundles [Google liblc3](Vendor/liblc3/UPSTREAM.txt) with its [Apache 2.0 license](Vendor/liblc3/LICENSE). The DJI plate on the icon and 3D model identifies the supported hardware. The MIT license does not cover third-party trademarks. All marks belong to their respective owners.

- Protocol and receiver references include [MicFlow](https://github.com/Lucas-learner/MicFlow) · [dji-mic-mini](https://github.com/josh-vincent/dji-mic-mini) · [mickey](https://github.com/shaanguan/mickey).
