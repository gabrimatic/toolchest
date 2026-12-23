# Toolchest specification

Single source of truth. README.md and docs/PLATFORM.md describe what ships; this file states what must be true. A change that breaks a line here is a bug; a feature missing here is not in scope.

## 1. Product

A free macOS menu bar app of power tools, each with a switch of its own. macOS 26 or later, Apple silicon, Swift 6, built with `build.sh`. MIT, no account, no network, no telemetry. Bundle ids are `info.gabrimatic.toolchest`, `.finder` and `.widgets`.

Windows, permissions, menus, login item, launch and icon code live in Sources/Kit, the same files in every app of this family.

## 2. Defaults (hard rule)

- On a fresh profile only Keep Awake and Color Picker are on, both as menu items. Nothing changes how the Mac behaves and no hotkey is registered.
- Switching one tool on brings that tool and no other. In a module that was off, the rest of the module stays off. A module whose last tool goes off is off too.
- A module's own switch brings back the tools it had when it was last on. On a fresh profile that is every tool in Finder, Windows & Dock, Keyboard, Audio and Mail & Notes, except Mute while I type; Color Picker in Screen; Keep Awake in Utilities.
- Seven hotkeys have suggested keys, ⌃⌥⌘ plus a letter: Isolate Window I, Capture Text T, Capture and Translate Y, code scanning B, microphone M, next output O, next microphone U. The others start empty. A hotkey is taken from the system only while its tool is on.
- Settings live in the UserDefaults key `settings.v1`, one JSON document merged over the defaults. A value of the wrong kind, or one only a newer version knows, falls back alone and leaves the rest as it was. `onboarding.state` = `done` means the welcome window was finished.

## 3. Tools

### 3.1 Finder

- **Cut and paste:** ⌘X becomes ⌘C and is remembered as a cut; ⌘V becomes ⌥⌘V (Move Item Here) while the clipboard still holds those files. The cut counts as soon as Finder has put the files on the clipboard, for up to 2 s. Only in the file list, never in a text field.
- **Return opens, F2 renames.**
- **Reopen a closed window:** ⇧⌘T, up to 20, newest first, skipping folders that are gone. An info or settings window is not a folder.
- **New text file:** ⌥N makes `untitled.txt`, numbered when taken, and starts renaming it.
- **Paste as a file:** ⌘V with a picture or text and no files saves `Pasted Image <date>.png` or `Pasted Text <date>.txt`.
- **Right-click extras:** Copy Path, Open in Warp (Terminal without it), Open in VS Code, New File from Template, Move To, Copy To, Color Tag, Name by Content, Copy SHA-256, Remove Photo Location. While the tool is off, only Copy Path stays: the extension does that one itself. When Toolchest is not running, the extension starts it and the request goes through on the first click.
- **Name by Content:** the on-device model reads up to 40 files and proposes a name for each. Every name can be changed in the review, a file with nothing to go by can be given one, and nothing is renamed before Rename. Undo puts them all back.
- The current folder is the front Finder window's, or the Desktop when no window is open or the Desktop has the focus. Recents, AirDrop and searches have no folder, and the tool says so.
- Nothing is ever overwritten: a clash gets a number. Moving to the folder an item is already in does nothing. Long moves, copies and checksums run off the main thread and say when they are done.

### 3.2 Windows & Dock

- **Hold ⌘Q to quit:** a hold of 0.6 s (0.3 to 1.5) with a ring, or a second press within 0.45 s. ⌘W the same in chosen apps. Finder and Toolchest are exempt. Letting go of ⌘ first cancels, and nothing of the key reaches the app. The hold fires only if the keys are still down on the keyboard itself.
- **Isolate Window:** hides every other app. Again in the same app, it brings back exactly the apps it hid.
- **Green button:** fills the visible screen, again goes back. ⌥-click enters full screen, and in full screen the button leaves it.
- **Dock click:** on the icon of the app in front, hide, minimize or cycle. Only when that app has an open window, and only without ⌘, ⌥, ⌃ or ⇧; everything else stays the Dock's.
- **Middle-click quits:** hold, or click twice. Moving off the icon calls it off.

### 3.3 Keyboard

- **Hyper key:** Caps Lock is mapped to F18 per keyboard, and the event tap turns F18 into ⌃⌥⇧⌘. A lone tap sends esc if chosen. Capitals are switched off first, since nothing could switch them off after.
- **App hotkeys:** open or bring forward; again hides.
- **Drop-down Finder and terminal:** a window at the top of the screen, 45% of its height (25 to 90). Going back up it returns to the place and size it had.
- **Shortcut Inspector:** which open apps have a combination in a menu.
- Shortcuts go by letter, so ⌘Q is the key that types Q in the layout in use.

### 3.4 Screen

- **Capture Text:** Vision, accurate, on device. Lines come column by column, in the order the page is read. **Join broken lines** copies whole paragraphs instead and mends split words; no word is changed.
- **Capture and Translate**, **Capture and Summarize:** a floating panel. Model output is labelled, shown under the exact text, and never copied unless the user presses its button.
- **Scan QR codes and barcodes:** from the screen or a copied picture. Only `http` and `https` get an Open button.
- **Color Picker:** Hex, RGB or OKLCH, and the message shows the color.
- Selecting: drag; esc, a right click or the same hotkey stops; a click alone does nothing. It ends when the displays change, the screen sleeps or another user takes over.
- When macOS holds a capture back to ask its monthly question, Toolchest says so.

### 3.5 Audio

- **Mute the microphone:** hotkey and a menu bar icon that shows the live state. The mute follows a new default microphone, and unmuting lets go of every microphone muted on the way. **Mute while I type** acts only while the microphone is in use, ends 0.8 s after the last key, and lets go of the same microphone it muted, also when Toolchest quits.
- **Switch devices:** outputs and microphones in name order.
- **Cap the volume after sleep:** 50% by default, checked for 12 s after waking, also for an output that comes back later.
- **Music stays shut:** ends a Music launch when a media key was the last thing the user did, within 1.5 s, or when there was no click or key in the 2 s before.

### 3.6 Utilities

- **Keep Awake:** 15 or 30 minutes, 1, 2 or 5 hours, or until off.
- **Cleaning Mode:** section 4.
- **Dark Mode and desktop icons:** the second restarts Finder, and Finder is opened again only once it is gone.
- **Clear the clipboard:** after 30 s to 10 min and on sleep or lock; never while ⌘ is held, right after a paste, or something copied before the tool was on or after the item it watches.
- **Notifications:** clear all, open the top one.
- Left out on purpose: Grayscale, Night Shift, True Tone, Low Power Mode (no public API).

### 3.7 Mail & Notes

A `message://` link to the selected message, and the selected note's own link. Only from apps already open.

### 3.8 Pause

Pause, from the menu, the app menu, the Dock icon or General, gives keys, clicks, hotkeys and everything automatic back to the Mac until it is switched off. The menu still works and Keep Awake goes on.

## 4. Nobody gets locked out (hard rule)

The event tap stands between the user and the Mac. Every way it can fail ends by itself:

| What goes wrong | What happens |
| --- | --- |
| macOS switches the tap off | Everything held is let go, then the tap goes back on. More than 5 times in 20 s, or without the permission, it is taken down, Caps Lock is given back, and it gets one more try after 20 s |
| A key release is never seen | The next press of that key starts fresh. A held Hyper key is checked against the keyboard twice a second while it is held, and only then |
| A password field takes the keyboard (secure input) | No app gets keys then. The Hyper modifiers are let go as above, and Cleaning Mode does not start |
| Toolchest crashes or is killed while the Hyper key is on | A second copy of the program, asleep until then, removes the Caps Lock mapping and ends. It exists only while the Hyper key is on |
| Toolchest crashes in Cleaning Mode | macOS drops the tap and the black screens with the process |
| The Mac sleeps, locks, or another user takes over | Cleaning Mode ends, holds are cancelled. While locked or switched away, Caps Lock is an ordinary key |
| An app hangs | No question to another app runs on the tap's or the main thread without a short limit; Apple events run on their own |

Cleaning Mode: black on every display, keys, trackpad, mouse and media keys swallowed. Hold esc for 2 s to leave; it ends after 60 s, enforced by a timer and by the input gate itself. The overlay ignores the mouse. It takes the keys only once those of its own hotkey are up, and the esc that ends it reaches no app.

Quitting, `kill` included, puts back the Caps Lock mapping, power assertions, overlays, a microphone muted by typing, and the extension secrets.

## 5. Platform features

- **Finder channel:** a Mach message port and a fresh 256-bit secret in `~/Library/Application Support/Toolchest/IPC/finder.secret` (owner-only), written at every start. While the extras are on and Toolchest is not running, the file holds the word `asleep`, which opens nothing; with the extras off there is no file. The sandboxed extension may look up only that port and read only that file. Toolchest checks again: tool and extension on, Finder in front, every path in Finder's selection or the folder it shows, at most 5,000 paths or none at all. Writes use `O_CREAT|O_EXCL|O_NOFOLLOW` or `renamex_np(RENAME_EXCL)`. No URL scheme.
- **App Intents:** 25 actions covering every module, 10 with Siri phrases. An action whose tool is off refuses and names it.
- **Focus filter:** mute the microphone, guard ⌘Q everywhere, keep awake. The end of the Focus undoes only what the filter changed, also after a restart.
- **Controls and widgets:** Keep Awake, Mute Microphone, Next Output Device, Cleaning Mode, Hyper Key; widgets for Keep Awake and Audio Devices. Their own port and secret. Without Toolchest running they show off or "Open Toolchest".
- macOS 27.3 runs an app's actions, filters and controls only when a developer team signed it, so in these releases they do not run there yet.

## 6. Permissions

1. Every permission is optional and belongs to tools. The welcome window and Settings list only what the tools that are on need. Input Monitoring is never asked for: full Accessibility access covers it.
2. Each permission is one row, the same in the welcome window, in Settings, on a module's page and in the window of rule 5, named as this macOS names it, with one button and a live state. Allow… opens the right list in System Settings with Toolchest's window beside it and the steps in it, and Allowed appears by itself.
3. On macOS 27.3 and later only access to every app counts.
4. A tool that is on without its permission waits and never half-works. The sidebar marks its module, the page shows the row with its button, and the menu offers Finish Setup….
5. A tool used before it is allowed opens a small window with that row. Continue runs the tool.
6. Automation (Finder, System Events, Mail) is asked by macOS on the spot, the first time a tool uses it, or from its row. After a refusal the row leads to System Settings. The last answer is remembered for apps that are not running. Mail and System Events open in the background to be asked about, never otherwise.
7. The Finder extension is switched on in the list macOS opens from the Finder page.

## 7. Mac app behavior

1. While one of its windows is open, Toolchest is a regular app: Dock icon, menu bar, Command-Tab, and the window comes to the front with the keyboard. When the last one closes it goes back to the menu bar alone, and the app used before comes forward. Floating panels, messages and the screen selector take the keyboard at most, never the front.
2. The welcome window shows a live drawing, eight tools to choose from, the permissions those need, and Launch at login. A tool switched on there works at once. Its button, Esc and the close button end it the same way, and it never returns on its own. A first run cut short by quitting is not finished.
3. Settings has Tools, one page per module, General, Permissions and About, and opens on the page it was left on. A tool's own options show while it is on.
4. The menu: the name and state, Finish Setup… when a permission is missing, the tools that are on, Modules, Pause Toolchest, Settings… (⌘,), About, Quit (⌘Q).
5. The menu bar icon can be switched off; opening Toolchest again brings Settings.
6. Launch at login starts on and is registered when the welcome window closes, never before.
7. One instance. SIGTERM is a normal quit.
8. Opened from a disk image, Downloads or the Desktop, Toolchest offers to move itself to Applications first.

## 8. Design and accessibility

- docs/DESIGN.md is binding: ink, ice and the accent only, IBM Plex Sans on every surface the app draws, light and dark.
- The app icon, the menu bar image and the website come from one drawing in Sources/Toolchest/BrandMark.swift. SF Symbols are for ordinary interface symbols only.
- Reduce Motion: a short fade and no drop-down animation. Low Power Mode and a hot Mac: no drop-down animation. Increase Contrast: heavier borders and a darker dim.
- VoiceOver: a label and value on every control, and every message is announced.
- Several displays, Spaces, full screen: messages, panels and drop-downs follow the pointer's display; the selector and Cleaning Mode cover all of them.

## 9. Performance

Idle CPU near 0%, no polling at rest. Hotkeys through `RegisterEventHotKey`. The event tap exists only while a tool that needs it is on. A page with permission rows looks again every 0.7 s while it is on screen, and nothing else repeats without a cause.

## 10. Security

Input is untrusted, every failure fails closed. Nothing leaves the Mac. Keys and clipboard contents are never recorded or logged; the clipboard tools read the change count and the kinds of data, and Paste as a file reads the contents only when asked to. Text in a screenshot steers nothing. No secrets in logs.

## 11. Not included

Quitting idle apps, quit all apps, switching the default browser without the macOS prompt, AirDrop auto-accept, archiving Downloads, private trackpad gestures, settings export between Macs, iCloud sync.

## 12. Release

1. `scripts/package.sh` signs with the project's own certificate, the same one every time, so an update keeps its permissions. It writes `Toolchest-<version>.zip`, `Toolchest-<version>.dmg` and `SHA256SUMS.txt` into `dist/` and checks them.
2. `install.sh` checks the SHA-256, the signature and, from 1.1.0 on, the certificate.
3. README, PLATFORM and this file agree.
