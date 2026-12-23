# Toolchest

[![Release](https://img.shields.io/github/v/release/gabrimatic/toolchest.svg)](https://github.com/gabrimatic/toolchest/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![Platform: macOS 26+](https://img.shields.io/badge/platform-macOS_26+-lightgrey.svg)]()
[![Apple Silicon](https://img.shields.io/badge/Apple_Silicon-native-blue.svg)]()
[![Swift 6](https://img.shields.io/badge/Swift-6-orange.svg)]()

**Power tools for your Mac, in the menu bar. You switch on the ones you want, one by one.**

Toolchest is a free menu bar app for anyone who wants what macOS leaves out: cut and paste files in Finder, a quit guard for Command-Q, Caps Lock as a Hyper key, text from any region of the screen, a mic mute you can reach from anywhere, Keep Awake, a cleaning mode. Nothing changes how your Mac behaves until you switch it on, and Toolchest asks only for the permissions your tools need. No account, no network, no telemetry.

[Website](https://gabrimatic.github.io/toolchest/) · [Download](https://github.com/gabrimatic/toolchest/releases/latest) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md)

<p align="center">
  <img src="assets/hero.png" width="860" alt="Toolchest's Settings with a switch for each module, a panel with translated text from the screen, a summary written on the Mac, and eight more tools listed by what they do">
</p>

## Install

One line. It downloads the latest release, checks its SHA-256 against `SHA256SUMS.txt`, installs to `/Applications` and opens Toolchest:

```bash
curl -fsSL https://raw.githubusercontent.com/gabrimatic/toolchest/main/install.sh | bash
```

To read it first: [install.sh](install.sh). Options: `--no-open`, `TOOLCHEST_VERSION=1.0.0`, `TOOLCHEST_INSTALL_DIR=$HOME/Applications`.

Or download `Toolchest-<version>.dmg` (or the `.zip`) from [Releases](https://github.com/gabrimatic/toolchest/releases/latest) and drag Toolchest to Applications.

### First Open

Toolchest is free and open source. Releases are signed with the project's own certificate, not notarized by Apple, so macOS blocks the first open of a copy you downloaded in a browser. `install.sh` does not hit this.

1. Open Toolchest. macOS says it cannot verify the app. Choose **Done**.
2. Open **System Settings > Privacy & Security** and scroll to **Security**.
3. Next to the note that Toolchest was blocked, click **Open Anyway** and confirm.

You do this once per download. Every release from 1.1.0 on carries the same signature, so macOS knows an update as the same app and keeps its permissions. Coming from 1.0.0, allow Toolchest once more: Settings > Permissions shows how.

## What It Does

Toolchest has 30 tools in seven modules, and each tool has a switch of its own. Switching one on brings that tool and no other.

| Module | What it does |
| --- | --- |
| [Finder](#finder) | Cut and paste files, open with Return, reopen closed windows, new files and right-click extras |
| [Windows & Dock](#windows--dock) | A guard on ⌘Q, one window on its own, Dock clicks and a green button that fills the screen |
| [Keyboard](#keyboard) | Caps Lock as a Hyper key, app hotkeys, drop-down windows and a Shortcut Inspector |
| [Screen](#screen) | Copy text from anywhere, translate it, summarize it, scan codes and pick colors |
| [Audio](#audio) | Mute the microphone, switch devices, cap the volume after sleep and keep Music shut |
| [Utilities](#utilities) | Keep Awake, Cleaning Mode, Dark Mode and desktop icons, clipboard clearing and notifications |
| [Mail & Notes](#mail--notes) | Copy a link to the selected message or note |

On top of those: [25 Shortcuts actions, a Focus filter, Control Center controls and desktop widgets](#shortcuts-focus-controls-and-widgets).

| | |
|---|---|
| <img src="assets/settings-tools.png" alt="Settings on the Tools page: a live picture of three tools and a switch for each module"> | <img src="assets/capture-text.png" alt="Capture and Translate: a panel with German text, its English translation and a Copy button"> |
| **Settings.** Everything at a glance, one page per module, one switch per tool. | **Capture and Translate.** Drag over any region; the translation opens beside the original. |
| <img src="assets/summary.png" alt="Capture and Summarize: the exact text above a summary labelled as written by Apple Intelligence, with a Copy button for each"> | <img src="assets/cleaning-mode.png" alt="Cleaning Mode: a black screen with a ring around esc, and a line that says to hold it for 2 seconds to leave"> |
| **Capture and Summarize.** The exact text next to a labelled on-device summary. | **Cleaning Mode.** Wipe the keyboard and trackpad; hold Esc to leave. |

### Defaults

After the first launch only two things are on: **Keep Awake** and **Color Picker**, both items in the menu. Neither does anything until you use it, and no hotkey is registered. The welcome window offers eight tools to start with; the rest are in Settings (menu bar icon > Settings…).

- A tool switched on in a module that was off comes alone. The module's own switch, on its page, on the Tools page or in the menu's **Modules** list, brings back the tools it had when it was last on.
- Seven hotkeys come suggested, ⌃⌥⌘ plus a letter: Isolate Window (I), Capture Text (T), Capture and Translate (Y), code scanning (B), microphone (M), next output (O), next microphone (U). The others start empty. To change one, click it and press the new keys; Esc keeps the old one and Delete clears it. What already uses the same keys, in macOS, in most apps or in Toolchest, is said under it.
- Shortcuts go by letter. On a French or Dvorak keyboard, ⌘Q is the key that types Q there.

### Finder

- **Cut and paste files.** ⌘X, then ⌘V in another folder, moves the files. Only in Finder's file list, never in a text field.
- **Return opens, F2 renames.** Return opens what is selected. On Mac keyboards F2 needs fn unless "Use F1, F2… as standard function keys" is on.
- **Reopen a closed window.** ⇧⌘T brings back the last closed Finder window or tab, up to 20, in place of Finder's own Show Tab Bar.
- **New text file.** ⌥N makes `untitled.txt` in the folder you are in, ready to be named.
- **Paste a picture or text as a file.** ⌘V saves it as `Pasted Image <date>.png` or `Pasted Text <date>.txt`. Copied files still paste as files.
- **Right-click extras.** Copy Path, Open in Warp (Terminal if Warp is missing), Open in VS Code (when installed), New File from Template… (from `~/Library/Application Support/Toolchest/Templates`), Move To…, Copy To…, Color Tag, Name by Content…, Copy SHA-256 and Remove Photo Location. Nothing is ever overwritten: a clash gets a number. When Toolchest is not running, the first click starts it and does the job. With the extras off, only Copy Path stays.
- **Name by Content…** The Apple Intelligence model on this Mac reads the selected files (text, Word, RTF, PDF, scans and images, up to 40 at a time) and proposes a real name for each, like `Northwind Invoice 8841 October 2026.txt`. You see every new name first, change any of them, untick what you don't want and press Rename. Undo puts them all back.
- **Remove Photo Location** never touches the original. It writes `<name> (no location).<ext>` next to it, keeps every other tag and checks that the copy has no GPS before keeping it.

The extension is sandboxed and does only Copy Path itself, so that one stays for as long as the extension is on in System Settings. Everything else goes to the app over a private channel that web pages and sandboxed apps cannot reach, and the app checks again that Finder is in front and that every path is in Finder's selection or the folder it shows. Details: [SECURITY.md](SECURITY.md).

### Windows & Dock

- **Hold ⌘Q to quit.** A ring fills next to the pointer while you hold (0.6 s, or 0.3 to 1.5 s in Settings). Pressing twice works too. Add apps to give ⌘W the same guard. Finder and Toolchest are left alone.
- **Isolate Window.** A hotkey hides every other app. The same again brings back the ones it hid.
- **Green button fills the screen.** Click it to fill the visible screen, click again to go back. ⌥-click enters full screen, and in full screen the button leaves it as ever.
- **Click the active app's Dock icon.** It hides the app, minimizes its windows or cycles through them, as you choose. An app with no window open keeps the Dock's own click.
- **Middle-click a Dock icon to quit.** Hold the button, or click twice. Moving off the icon calls it off.

### Keyboard

- **Caps Lock is a Hyper key.** Held, it is ⌃⌥⇧⌘ all at once, for hotkeys no app uses. It no longer types capitals while this is on. A quick tap on its own can send Esc.
- **App hotkeys.** A key opens an app or brings it forward. The same key again hides it.
- **Drop-down Finder** and **Drop-down terminal.** A key brings a window of Finder or Warp (Terminal if Warp is missing) down from the top of the screen, at 25% to 90% of its height. The same key sends it back to the place and size it had.
- **Shortcut Inspector.** Press a shortcut and see which open apps have it in a menu.

### Screen

- **Capture Text.** Drag over anything on screen, a picture or a video too, and its text is copied, column by column in the order you would read it. **Join broken lines** copies whole paragraphs instead of the lines on screen and mends split words. No word is changed.
- **Capture and Translate.** The same, translated on this Mac with Apple's Translation, in a panel with a Copy button. Into the Mac's language or one of 16 others. A language that is not downloaded yet brings up macOS's own download prompt.
- **Capture and Summarize** (Apple Intelligence). A short summary under the exact text, labelled as model output. It is never copied unless you press Copy Summary.
- **Scan QR codes and barcodes.** From the screen, or from a picture you copied. You see the result before anything opens, and only `http` and `https` links get an Open button.
- **Color Picker.** Click any pixel to copy its color as Hex, RGB or OKLCH.

### Audio

- **Mute the microphone.** A hotkey, and a menu bar icon that always shows whether you can be heard (click it to switch). The mute follows you to another microphone.
- **Mute while I type.** During a call, typing mutes the microphone until you stop.
- **Switch devices with a hotkey.** Step through your speakers, headphones and microphones.
- **Cap the volume after sleep.** When the Mac wakes louder than you chose (50% at first), the volume goes down, also on headphones that come back a few seconds later.
- **Music stays shut.** Closes Music when a media key or your headphones open it. Opening it yourself still works.

### Utilities

- **Keep Awake.** Keeps the Mac and its screen on for 15 or 30 minutes, 1, 2 or 5 hours, or until you stop it. The menu shows the time left.
- **Cleaning Mode.** Black screens, and a keyboard, trackpad and mouse that do nothing, so you can wipe them. Hold Esc for 2 seconds to leave. It always ends after a minute, and when the Mac sleeps or locks.
- **Dark Mode and desktop icons.** Switch either one from the menu. Desktop icons restart Finder.
- **Clear the clipboard.** Forgets what you copied after 30 seconds to 10 minutes, and when the Mac sleeps or locks. Never while you paste, and never something you copied before switching this on.
- **Clear and open notifications.** Hotkeys for the notifications on screen.

### Mail & Notes

- **Copy a message's link.** A `message://` link that opens the selected Mail message again.
- **Copy a note's link.** The selected note's own link, through Notes' own Copy Link command, when Notes offers one.

Both read only from apps that are already open.

### Shortcuts, Focus, Controls and Widgets

- **Shortcuts and Spotlight.** 25 actions cover every module, and Siri knows ten of them. An action whose tool is off says which one to switch on. Recognize Text in Image, Summarize Text and Translate Text work on what you hand them.
- **Focus filter.** Mute the microphone, guard ⌘Q in every app, or keep the Mac awake while a Focus is on. The end of the Focus undoes only what the filter changed.
- **Controls** for Control Center and the menu bar: Keep Awake, Mute Microphone, Next Output Device, Cleaning Mode, Hyper Key.
- **Widgets** for the desktop: Keep Awake and Audio Devices.

macOS 27.3 runs these only for an app signed by a developer team, so in these releases they do not run there yet. See [Limits](#limits).

### Windows, Menus and Pause

Toolchest lives in the menu bar. While Settings or another of its windows is open, it has a Dock icon, a menu bar and a place in Command-Tab like any Mac app. Close the window and it goes back to the menu bar.

- The menu holds the tools you switched on, **Modules**, **Pause Toolchest**, **Settings…** (⌘,), **About Toolchest** and **Quit Toolchest** (⌘Q).
- **Pause Toolchest** gives keys, clicks and hotkeys back to the Mac until you switch it off, for a game or another keyboard tool. The menu still works.
- Settings opens on **Tools**, everything at a glance, with one page per module below it, then General, Permissions and About.
- You can hide the menu bar icon in General. Open Toolchest again from Spotlight or Finder to reach Settings.
- Launch at login starts on. It is set up when you close the welcome window, and its switch is there and in General.

### Nobody Gets Locked Out

A tool that handles your keys has to let go of them when something goes wrong. When macOS switches Toolchest's key handling off, when a key release goes missing, when a password field takes the keyboard, or when the Mac sleeps or locks, everything Toolchest holds is let go. If Toolchest crashes while Caps Lock is a Hyper key, a helper that sleeps until then gives Caps Lock back. Quitting, `kill` included, puts back everything it changed. The full list is in [docs/SPEC.md](docs/SPEC.md#4-nobody-gets-locked-out-hard-rule).

### Look and Feel

- **Trackpad feedback** (General, on at first): a light tap when a ⌘Q hold starts and ends, a module flips, a hotkey is recorded or Cleaning Mode ends.
- Motion follows Reduce Motion. Low Power Mode and a hot Mac also skip the drop-down animation. Contrast follows Increase Contrast.
- Toolchest draws its own windows and cards in [IBM Plex Sans](https://github.com/IBM/plex), Copyright © 2017 IBM Corp. with Reserved Font Name "Plex", bundled unmodified under the [SIL Open Font License 1.1](Resources/Fonts/OFL.txt).

## Requirements

- macOS 26 or later
- A Mac with Apple silicon (M1 or later). There is no Intel build.
- Apple Intelligence turned on, only for Capture and Summarize, the Summarize Text action and Name by Content

## Permissions

Every permission is optional and belongs to the tools that need it. The welcome window and Settings > Permissions list only what the tools you switched on need.

| Permission | Needed by |
| --- | --- |
| **System & App Protection Override** | The keys in Finder, Hold ⌘Q, Dock clicks, the green button, the Hyper key, drop-down windows, Mute while I type, Cleaning Mode, clearing the clipboard, notifications, note links and the Shortcut Inspector. This is macOS 27.3's name for full Accessibility access. macOS 27.0 to 27.2 calls it **Device Control and Data Access**, and macOS 26 **Accessibility** |
| **Screen & System Audio Recording** | Capture Text, Capture and Translate, Capture and Summarize, and codes on screen. Only the part you drag over is read, and no audio is recorded |
| **Automation: Finder** | The folder you are in, for new files, pasted files and reopening windows, and your selection, for the right-click extras |
| **Automation: System Events** | Dark Mode |
| **Automation: Mail** | Message links |
| **Finder extension** | The right-click extras. Settings > Finder has the button to the list macOS keeps it in |

Each has an **Allow…** button. System Settings opens with Toolchest's window beside it, which says what to press and shows a check mark the moment it is done. For the first one on macOS 27.3 that is:

1. Click **+** under the list and choose **Toolchest**, under Recently Requested.
2. Choose **Override System Protections** and confirm. **Choose Apps** is not enough, since the tools work with every app.

macOS asks about Automation on the spot, the first time a tool uses it. About once a month it also asks whether Toolchest may go on reading the screen, and a capture waits until you choose **Allow**.

A tool without its permission waits, and everything else works. Settings marks its module and shows the button on its page. If you use such a tool, a window opens with the same button and then carries on.

<p align="center">
  <img src="assets/welcome.png" width="460" alt="Toolchest's welcome window with eight tools to choose from and a Launch at login switch">
</p>

To see the welcome window again, use **Show Again** in Settings > Permissions.

If the right-click menu stays missing after you turn on the extension, relaunch Finder: hold Option, right-click the Finder icon in the Dock and choose Relaunch.

## Privacy

Everything runs on your Mac. Toolchest makes no network calls and has no accounts, analytics or telemetry. Text recognition (Vision), translation (Apple Translation), summaries and naming files by content (Apple Intelligence) all run on device.

- Toolchest never records keystrokes or clipboard contents. It watches only for the few key combinations of the tools you switched on and passes everything else through untouched, and it watches at all only while such a tool is on.
- Clearing the clipboard looks at whether it changed, never at what was copied.
- At rest nothing polls: Toolchest reacts to keys, clicks and what macOS announces.
- It uses one private system call, loaded at run time, to read a permission's state without a prompt. Without it the public calls decide.
- Settings live in `~/Library/Preferences/info.gabrimatic.toolchest.plist`. Templates and the extension channel's files live in `~/Library/Application Support/Toolchest`.

Trust boundaries: [SECURITY.md](SECURITY.md).

## Limits

- **Finder.** Windows that show Recents, AirDrop or a search have no folder, so ⌥N and pasting as a file say so there. Name by Content reads images and scanned PDFs on macOS 27; on macOS 26 it names files that hold text.
- **Windows & Dock.** Dock folders and stacks are ignored. Apps whose green button only zooms keep it that way, and some apps limit their own window size.
- **Keyboard.** While a password field has the keyboard, macOS keeps every key from every other app, so the key tools rest until it is closed. Windows cannot be placed above the menu bar, so a drop-down grows from under it. The Shortcut Inspector sees menu items only.
- **Screen.** Translation covers the languages Apple's Translation supports.
- **Audio.** The Music check goes by timing: a launch with no click or key before it, from Siri or a script, counts as automatic. A microphone without a mute that macOS can set cannot be muted, and Toolchest says so.
- **Utilities.** Notifications are reached only while they are on screen or Notification Center is open. Something a script copies without a key or a click is not noticed, so it is not cleared.
- **Shortcuts, Focus, controls and widgets.** macOS 27.3 runs an app's Shortcuts actions, Focus filter, controls and widget buttons only when the app is signed by a developer team, so in these releases they do not run there yet.
- **Left out on purpose.** Grayscale, Night Shift, True Tone and Low Power Mode switches have no public macOS API. Left out for safety: quitting idle apps, quit all apps, switching the default browser without the macOS prompt, AirDrop auto-accept or auto-move, archiving or renaming Downloads, private trackpad gestures, and exporting settings between Macs.

Every system capability Toolchest uses and the ones it leaves out: [docs/PLATFORM.md](docs/PLATFORM.md).

## Build from Source

Requirements: Xcode 27 or later (Swift 6).

```bash
git clone https://github.com/gabrimatic/toolchest.git
cd toolchest
./build.sh --install
```

`scripts/package.sh` builds the release files into `dist/`. Details: [CONTRIBUTING.md](CONTRIBUTING.md).

## Uninstall

1. Quit Toolchest from its menu. This puts back Caps Lock and every other change it made.
2. Delete Toolchest from Applications. The login item goes with the app.
3. Delete its settings and files:

```bash
defaults delete info.gabrimatic.toolchest
rm -rf "$HOME/Library/Application Support/Toolchest"
```

To clear what macOS keeps, select Toolchest in **System Settings > Privacy & Security > System & App Protection Override** and **Screen & System Audio Recording** and press the minus button.

## Contributing

Bug reports, ideas and pull requests are welcome: [CONTRIBUTING.md](CONTRIBUTING.md). Everyone taking part follows the [Code of Conduct](CODE_OF_CONDUCT.md). Security reports go through [SECURITY.md](SECURITY.md).

## License

MIT. See [LICENSE](LICENSE).

## Trademarks

Apple, Mac, macOS, Finder, Dock, Mail, Notes, Music, Terminal, Spotlight, Siri, Shortcuts, Control Center, Apple Intelligence, Force Touch, Xcode and Swift are trademarks of Apple Inc., IBM and Plex are trademarks of International Business Machines Corporation, VS Code is a trademark of Microsoft Corporation, Warp and Buy Me A Coffee are trademarks of their owners, and Toolchest is independent of all of them.

---

Created by [Soroush Yousefpour](https://gabrimatic.info)

[!["Buy Me A Coffee"](https://www.buymeacoffee.com/assets/img/custom_images/orange_img.png)](https://www.buymeacoffee.com/gabrimatic)
