# Platform audit

What macOS 26/27 and this class of Mac (Apple silicon, ProMotion, Force Touch, notch, multiple displays) offer, and what Toolchest does with each. "Adopted" means it ships; "Not adopted" gives the reason. The features use public APIs only. The shared window and permission code reads one private call, listed below, and works without it.

## Adopted

| Capability | Framework | Where Toolchest uses it |
| --- | --- | --- |
| Liquid Glass | Icon Composer layers, system controls | The app icon, and the switches, sliders and pickers macOS draws. Messages, the hold ring, the hint pill and the panels are flat ink or paper cards (docs/DESIGN.md) |
| Regular app while a window is open | `NSApplication.setActivationPolicy` | An accessory app's window cannot be found again once it is covered, and macOS may refuse to bring it forward |
| Live drawing | SwiftUI `Canvas`, `TimelineView` | The welcome window and the Tools page. It stops when the window is not in front, and Reduce Motion shows a still |
| SF Symbols | SwiftUI `contentTransition(.symbolEffect)` | Ordinary interface symbols in ice or ink, one symbol swap on the hold ring and in messages |
| Bundled type | `CTFontManagerRegisterFontsForURL` | IBM Plex Sans (SIL Open Font License) on every surface the app draws itself, in the app and in the widget extension; native controls keep the system font |
| ProMotion 120 Hz | `NSScreen.displayLink` (`CADisplayLink`) | Drop-down windows grow one step per display refresh |
| Force Touch haptics | `NSHapticFeedbackManager` | Tick when a hold ring starts, a region is picked or a module flips; commit when a guarded quit fires or cleaning mode ends; a tap when a shortcut is recorded. Switch in General |
| App Intents | `AppIntents` | 25 actions covering every module: Keep Awake, Cleaning Mode, Dark Mode, desktop icons, notifications, Capture Text, Translate, Summarize, code scan, color picker, mic mute, device switching, output device (with an `AppEntity` of devices), Isolate, drop-downs, Hyper key, Mail and note links, module switches, Settings, and headless Recognize Text in Image, Summarize Text and Translate Text. Ten have Siri phrases (`AppShortcutsProvider`). An action whose tool is off refuses and names it |
| Permission request APIs | `AXIsProcessTrustedWithOptions`, `CGRequestScreenCaptureAccess`, `AEDeterminePermissionToAutomateTarget` | The same rows everywhere ask macOS directly. macOS 27.3 shows no prompt for full Accessibility access; it lists Toolchest under **+** as recently requested, and the row says what to press |
| `kAXTrustedCheckTargetAllApplications` | Accessibility | macOS 27.3 lets a user allow control of chosen apps only, and the plain check says yes to that too |
| `TCCAccessPreflight` | Private, loaded at run time | Tells "never asked" from "refused", live. Without it the public checks decide |
| Apple events | `NSAppleEventDescriptor.sendEvent` | Asks Finder for the folder and the selection, Mail for a message's ID, and tells System Events to switch the appearance. Each on a thread of its own with a time limit, so an app that hangs holds nothing up |
| Keyboard layouts | `UCKeyTranslate` | Shortcuts go by letter in the layout in use |
| Secure input | `IsSecureEventInputEnabled` | Cleaning Mode does not start while a password field has the keyboard |
| Menu item images | `NSMenuItem.preferredImageVisibility` (macOS 27) | The menu bar menu and the Finder extension menu keep their SF Symbols; macOS 27 hides menu images unless an item asks to show them |
| Focus filters | `SetFocusFilterIntent` | Per Focus: mute the mic, guard ⌘Q in every app, keep the Mac awake; undone when the Focus ends (only what the filter itself changed) |
| Control Center and menu bar controls | WidgetKit `ControlWidget` | Keep Awake, Mute Microphone, Next Output Device (shows the device), Cleaning Mode, Hyper Key |
| Desktop widgets | WidgetKit | Keep Awake (live countdown, toggle) and Audio Devices (output, input, mic mute button) |
| On-device Apple Intelligence | `FoundationModels` | Capture and Summarize, the Summarize Text action, and Name by Content, which reads selected files and proposes names in a review panel. Availability is checked first and every unavailable reason is explained. For a summary, one `LanguageModelSession` with short instructions streams plain text into the panel, and text is cut to the model's own context size (`contextSize`, `tokenCount`). Name by Content generates one `@Generable` name per file and sends images and scanned pages as attachments on macOS 27. The summary is labelled as model output and shown beside the exact text; it never replaces copied text. Joining broken lines is Vision's page layout and plain code (TextReflow), so nothing in a screenshot can steer it |
| Translation | `Translation` | Capture and Translate and the Translate Text action share one route (detect, same-language check, `LanguageAvailability`): installed pairs translate headless, others go through the system download sheet (the action asks for the download instead) |
| Vision | `Vision` (`RecognizeTextRequest`, `RecognizeDocumentsRequest`, `DetectBarcodesRequest`) | Lines in reading order, whole paragraphs for Join broken lines, translation and summaries, code scanning, Recognize Text in Image, naming a picture the model refuses |
| ScreenCaptureKit | `SCScreenshotManager.captureImage(in:)` | Region capture across displays. About once a month macOS asks whether it may go on, and the capture waits for the answer |
| Natural Language | `NLLanguageRecognizer` | Source language for translation |
| PDFKit | `PDFDocument` | Name by Content reads the first pages' text, or the first page as a picture for a scan |
| ImageIO | `CGImageSource`, `CGImageDestination` | Remove Photo Location copies the image without GPS and keeps the other tags |
| CryptoKit | `SHA256` | Copy SHA-256 |
| Core Audio | HAL properties and listeners | Mute, device switching, volume cap, mic-in-use detection |
| Power and heat | `ProcessInfo.isLowPowerModeEnabled`, `thermalState`, their notifications | Low Power Mode or a serious/critical thermal state turn off the drop-down animation |
| Accessibility | `NSWorkspace` display options, VoiceOver | Reduce Motion: a short fade and no drop-down animation. Increase Contrast: thicker selector border, darker dim, heavier card outline, stronger ring track. Reduce Transparency: the cards are opaque already. VoiceOver: labels and values on every control, and every message is announced |
| Multiple displays, Spaces, full screen | AppKit | Selector covers every display; messages and drop-downs follow the pointer's display; the green button fills the display holding most of the window; overlays join all Spaces and show over full-screen apps; cleaning mode re-covers displays plugged in mid-clean |
| Global hotkeys | Carbon `RegisterEventHotKey` | All hotkeys, no permission, no idle cost |
| Event taps, Accessibility | `CGEventTap`, AX | One tap on its own thread, only while a tool that needs it is on. It recovers by itself from being switched off, from lost key releases and from a lost permission |
| HID key mapping | `IOHIDEventSystemClient`, `IOHIDManager`, `IOHIDSetModifierLockState` | Hyper key per keyboard, applied again when a keyboard connects, given back while the screen is locked and, by a sleeping helper process, after a crash |
| Login item | `SMAppService` | Launch at login, registered when the welcome window closes |
| Finder Sync | `FinderSync` | Right-click extras over an authenticated channel. While the tool is off, only Copy Path stays |

## Not adopted

| Capability | Why not |
| --- | --- |
| Input Monitoring | Full Accessibility access covers listening for keys, so there is no second permission to ask for. |
| Grayscale, Night Shift, True Tone, Low Power Mode switches | No public API; they live in private frameworks or need root. |
| Live Activities on the Mac | No Mac surface for third-party apps. |
| Touch Bar | Not on current Macs. |
| Notch-area UI | Toolchest's surfaces are the menu bar item, messages and panels; nothing gains from sitting around the notch. |
| Camera, Continuity Camera, Handoff | Nothing in Toolchest's modules needs them. |
| iCloud sync of settings | Settings export between Macs is excluded on purpose. |
| Spotlight indexing of content (`CSSearchableIndex`) | Toolchest keeps no user content to index; its actions already appear in Spotlight through App Intents. |
| Image Playground, Writing Tools hooks | Toolchest's text tools act on captured screen text, in panels that keep the exact text beside the model's output. |
| App groups for extension data | Needs a provisioning profile on macOS 15 and later; the extensions use owner-only secret files and private Mach ports instead. |

## Limits worth knowing

- macOS 27.3 runs an app's Shortcuts actions, Focus filter, controls and widget buttons only when a developer team signed the app, so in these releases they do not run there yet.
- Widgets and controls talk to the running app. Without Toolchest running they show "off" or "Open Toolchest".
- While a password field has the keyboard, macOS keeps every key from every other app, so the key tools rest until it is closed.
- Haptics play only while a finger rests on a Force Touch trackpad.
- Apple Intelligence features need Apple Intelligence turned on; Toolchest says why when it's unavailable, and Capture and Summarize still shows the exact text.
