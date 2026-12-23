# Security Policy

## Privacy by Design

- **All processing is local.** Text recognition, translation, summaries, naming files by content, scanning and every other feature run on your Mac.
- **No network calls.** Toolchest opens no connections. Translation and summaries use Apple's on-device frameworks.
- **No keystroke or clipboard recording.** Clearing the clipboard reads only whether it changed, and pasting as a file reads it only when you press ⌘V for that. The event tap matches only the combinations of the tools you switched on and passes everything else through.
- **No telemetry, no analytics, no accounts, no cloud.**
- **Nothing stays that should not.** Everything Toolchest changes on the system (the Caps Lock mapping, power assertions, overlays, a microphone muted by typing, the extension secrets) is put back when Toolchest quits or the tool is switched off. The Caps Lock mapping is also put back after a crash, by a helper that sleeps until then.

## Permissions

| Permission | Why | Scope |
|------------|-----|-------|
| **System & App Protection Override** (full Accessibility access) | The keys in Finder, the ⌘Q guard, the Hyper key, Dock clicks and Cleaning Mode; reading the Dock, menus and Notification Center | Only while a tool that needs it is on |
| **Screen & System Audio Recording** | Capture Text, Capture and Translate, Capture and Summarize, code scanning | The part you drag over, one picture per capture, never audio |
| **Automation** (Finder, System Events, Mail) | Current folder and selection, Dark Mode, message links | Asked at first use, per app |
| **Finder extension** | Right-click menu in Finder | Sandboxed |

Toolchest asks only for what the tools you switched on need, through macOS's own request, and never flips a privacy switch itself. A tool without its permission waits. No other permission is requested: no Input Monitoring, Full Disk Access, camera, microphone, contacts or location.

## Stored Data

| Data | Location |
|------|----------|
| Settings | `~/Library/Preferences/info.gabrimatic.toolchest.plist` |
| New File templates | `~/Library/Application Support/Toolchest/Templates` |
| Extension secrets | `~/Library/Application Support/Toolchest/IPC`, rewritten at every start and taken away on quit |

`defaults delete info.gabrimatic.toolchest` resets everything.

## Trust Boundaries

| Boundary | Trust Level | Notes |
|----------|-------------|-------|
| Toolchest app | Trusted | Built from this repository; runs with your user's rights |
| Finder extension and widget extension | Sandboxed | Each may look up one Mach port and read one secret file, nothing else |
| Messages from the extensions | Authenticated, then validated | Each carries a fresh 256-bit secret from an owner-only file in `~/Library/Application Support/Toolchest/IPC`, rewritten at every start and taken away on quit. While the right-click extras are on and Toolchest is not running, the file holds the word `asleep`, which is not a secret and opens nothing. Toolchest then checks again that the tool is on, Finder is in front, and every path exists, is in Finder's selection or the folder it shows, and is a real folder where one is needed (symlinks resolved) |
| File writes | Never overwrite | `O_CREAT\|O_EXCL\|O_NOFOLLOW`; the photo copy is staged privately and moved with `renamex_np(RENAME_EXCL)` |
| Captured text and files | Untrusted input | Joining broken lines uses the page's layout and plain rules, so text in a screenshot cannot steer it. Summaries and proposed file names are model output: shown as such, and nothing happens with them until you say so |
| Apple frameworks | System | Vision, Translation, Apple Intelligence run on device |
| Release downloads | Signed with the project's own certificate | Self-signed and not notarized. Checksums are in `SHA256SUMS.txt` on each release page, and `install.sh` verifies both |

## Verifying a Download

```bash
shasum -a 256 -c SHA256SUMS.txt --ignore-missing
codesign --verify --strict --verbose=2 /Applications/Toolchest.app
codesign --verify -R='identifier "info.gabrimatic.toolchest" and certificate leaf = H"af886396ab83ddd65e76624977d031066311e58b"' /Applications/Toolchest.app
```

The last line passes only for a build signed with this project's release certificate, which every release from 1.1.0 on carries. `install.sh` runs the same checks before it installs anything.

## Supported Versions

Only the latest release receives fixes.

## Vulnerability Reporting

Report vulnerabilities responsibly:

1. **Do not open a public issue.**
2. Use [GitHub's private vulnerability reporting](https://github.com/gabrimatic/toolchest/security/advisories/new) to submit.
3. Include:
   - Steps to reproduce
   - Demonstrated impact
   - Affected version and macOS version
   - Suggested fix (if any)

Expect acknowledgment within 48 hours.
