# Contributing

Bug reports, ideas and pull requests are welcome.

## Dev Setup

Requirements: macOS 26 or later on Apple silicon, and Xcode 27 or later (Swift 6).

```bash
git clone https://github.com/gabrimatic/toolchest.git
cd toolchest
./build.sh --install
```

Toolchest has no Xcode project and no package dependencies: `build.sh` compiles with `swiftc`.

Your own builds are signed ad hoc, so macOS can ask for permissions again after a rebuild. To keep your grants, create a self-signed code signing certificate and build with `TOOLCHEST_SIGN_IDENTITY="My Local Signing" ./build.sh --install`.

## Project Structure

```
toolchest/
├── .github/                 # Issue and PR templates
├── Sources/Toolchest/       # The app: the tools, their settings pages, menu and Shortcuts actions
├── Sources/Kit/             # Windows, permissions, menus, launch and icon code, the same in every app of this family
├── Sources/ToolchestFinder/ # Finder Sync extension (sandboxed)
├── Sources/ToolchestWidgets/  # Controls and widgets extension (sandboxed)
├── Sources/Shared/          # The authenticated channel both extensions use
├── Resources/               # Info.plists, entitlements, typeface
├── scripts/                 # package.sh, make-icon.swift, dmg-background.swift
├── docs/                    # SPEC.md, PLATFORM.md, DESIGN.md, the website
├── assets/                  # README images
├── build.sh                 # Build and install
├── install.sh               # One-line installer for releases
├── README.md
├── LICENSE
├── CONTRIBUTING.md
├── CODE_OF_CONDUCT.md
└── SECURITY.md
```

[docs/SPEC.md](docs/SPEC.md) states what must be true; if the README or the code disagree with it, fix them to match, or change the spec in the same pull request.

## Code Style

- Swift 6 with strict concurrency; keep the build free of new warnings.
- Follow [docs/DESIGN.md](docs/DESIGN.md): the ink, ice and accent palette, IBM Plex Sans, SF Symbols as plain line icons, no gradients. Glass only on things you click, and never stacked on glass.
- `Sources/Kit` is shared by several apps. Keep app-specific code out of it.
- A new tool goes into `Tools.swift` with its switch, its words and the permissions it needs. The pages, the welcome window and the permission rows read them there.
- A tool that changes how the Mac behaves ships off by default and registers no hotkey until it is on.
- Public APIs only for the tools. No private frameworks, no launch agents.
- A tool without its permission waits and says so; it never half-works.
- Whatever Toolchest changes on the system (a key mapping, a power assertion, an overlay), it puts back on quit. Anything that can hold the keyboard also has to let go by itself: section 4 of the spec lists how.
- Nothing that asks another app a question runs on the main thread or the event tap's without a short limit.
- No network access, no analytics and no new dependency. A new permission needs a reason in the pull request.
- Respect Reduce Motion, Reduce Transparency and Increase Contrast, and give every control a VoiceOver label.

## PR Checklist

- `./build.sh` succeeds
- The change was tried on a real Mac with the tool on
- Light and dark appearance checked for visual changes, with a screenshot or clip in the pull request
- README and `docs/SPEC.md` updated if behavior changed
- A new tool that changes behavior ships off by default
- No credentials or personal data in any file
- The pull request says what changed and why

## Reporting Issues

Include:

- Toolchest version (Settings > About)
- macOS version and Mac model
- Which tools are on
- Steps to reproduce
- What you expected vs. what happened
- Relevant lines from `log show --last 5m --predicate 'subsystem == "info.gabrimatic.toolchest"' --info`

## Releases

1. Set `CFBundleShortVersionString` and raise `CFBundleVersion` in `Resources/Info.plist`, `Resources/FinderSync-Info.plist` and `Resources/Widgets-Info.plist`.
2. Run `scripts/package.sh` and look at `dist/`. It builds from a clean tree, signs with the release certificate, lays out the disk image, writes `Toolchest-X.Y.Z.zip`, `Toolchest-X.Y.Z.dmg` and `SHA256SUMS.txt`, and checks what it wrote.
3. Tag `vX.Y.Z`, push the tag, and attach the three files to a GitHub release of that tag.

The release certificate lives only in the maintainer's keychain. Do not add a signing identity or credentials to the repository.

## Security

Report vulnerabilities through [GitHub private vulnerability reporting](https://github.com/gabrimatic/toolchest/security/advisories/new), not public issues. Details: [SECURITY.md](SECURITY.md).
