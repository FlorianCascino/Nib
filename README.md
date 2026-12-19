# Nib

A light, native macOS menu bar assistant with a pixel mascot. v1 has three modules: clipboard history (with snippets), app-scoped shortcuts for PowerPoint/Word/Excel, and a focus timer. See [SPEC.md](SPEC.md).

## Build

Swift Package, no Xcode project. On a Mac with Xcode 26:

```sh
swift build            # compile
swift test             # tests
./build-app.sh         # dist/Nib.app + dist/Nib-build-0.zip (ad-hoc signed)
```

CI (`.github/workflows/build.yml`) does this on every push; pushes to `main` publish `Nib-build-N.zip` as GitHub Release `build-N`.

## Updating

Drop `Nib-build-N.zip` into `~/Office projects/2612 Assistant/Updates/`. Nib shows **Install build N** in its panel; that replaces `/Applications/Nib.app`, relaunches, and removes the zip and any loose copies.

## Permissions

- **Accessibility**: to paste into other apps and run app shortcuts.
- **Notifications** (optional): focus timer alerts.

## Measuring idle cost

```sh
scripts/measure.sh 60   # average/peak CPU and memory of the running app
```

## Data

- Clipboard history, snippets and focus sessions: `~/Library/Application Support/Nib/Nib.store` (SwiftData)
- App shortcuts: `~/Library/Application Support/Nib/app-shortcuts.json` (hand-editable)
- Settings and recorded shortcuts: `defaults read com.fcascino.nib`
