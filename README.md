# Nib

A light, native macOS menu bar assistant with a pixel mascot. v1 has three modules: clipboard history (with snippets), app-scoped shortcuts for PowerPoint/Word/Excel, and a focus timer. See [SPEC.md](SPEC.md).

## Requirements

- macOS 26 (Tahoe), Xcode 26
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`

## Build

```sh
scripts/build.sh test   # generate project, build, run tests
scripts/build.sh run    # build and launch the app
```

Or by hand:

```sh
xcodegen generate
open Nib.xcodeproj      # or:
xcodebuild -scheme Nib -destination 'platform=macOS' build test
```

The `.xcodeproj` is generated from `project.yml` and is not committed. Re-run `xcodegen generate` after adding or removing files.

### Signing

Without setup, the app is signed ad hoc. That runs fine, but macOS drops the Accessibility permission after each rebuild. To keep it, copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig` and put in your Apple development team ID.

## Permissions

- **Accessibility**: to paste into other apps and run app shortcuts.
- **Notifications** (optional): focus timer alerts.

## Release build

```sh
scripts/archive.sh                      # Developer ID signed zip in dist/
NOTARY_PROFILE=nib scripts/archive.sh   # also notarize (after `xcrun notarytool store-credentials nib`)
ADHOC=1 scripts/archive.sh              # ad-hoc signed, for this Mac only
```

## Measuring idle cost

```sh
scripts/measure.sh 60   # average/peak CPU and memory of the running app
```

## Data

- Clipboard history, snippets and focus sessions: `~/Library/Application Support/Nib/Nib.store` (SwiftData)
- App shortcuts: `~/Library/Application Support/Nib/app-shortcuts.json` (hand-editable)
- Settings and recorded shortcuts: `defaults read com.fcascino.nib`
