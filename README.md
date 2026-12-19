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
