# Nib: notes for coding agents

Read SPEC.md first. It is the source of truth for scope and the task list (section 6).

## Rules

- One task = one commit at least; PRs group a milestone. Keep diffs focused.
- Do tasks in order; each lists its dependencies.
- Swift 6 strict concurrency, default actor isolation = MainActor (set in Package.swift). Mark pure helpers `nonisolated` when they must run off the main actor.
- No force-unwraps outside tests.
- No third-party dependencies: the app must build with plain `swift build` (global shortcuts live in `Nib/Core/Hotkeys/KeyboardShortcuts.swift`). No resource bundles either; embed data in Swift.
- Don't invent features outside the spec. If unclear, ask and pick the simplest option meanwhile.
- Swift Package only, no Xcode project. No `#Preview` (not available to `swift build`).

## Building and shipping

A Linux container cannot build this app. GitHub Actions is the compiler:

- Every push runs `.github/workflows/build.yml` on a macOS runner: `./build-app.sh` (swift build → Nib.app → codesign with the certificate in the `NIB_SIGNING_P12` repository secret, CFBundleVersion = run number) and `swift test`.
- On `main` it also publishes `Nib-build-N.zip` in a GitHub Release `build-N`.
- Delivery: put that zip in `~/Office projects/2612 Assistant/Updates/` on Florian's Mac. Nib shows "Install build N" in its panel, swaps `/Applications/Nib.app`, relaunches and deletes the zip and loose copies (`Nib/App/Updater.swift`). Nib never downloads anything itself.
- The signing certificate must never be committed (the repository is public). A release without the secret fails on purpose.
- Never ask Florian to build. Iterate on CI failures yourself.

## Layout

See SPEC.md section 5.1. Modules live in `Nib/Modules/<Name>/`, never import each other, and talk through `EventBus` and the shared services in `Nib/Core/`.
