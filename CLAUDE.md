# Nib: notes for coding agents

Read SPEC.md first. It is the source of truth for scope and the task list (section 6).

## Rules

- One task = one commit at least; PRs group a milestone. Keep diffs focused.
- Do tasks in order; each lists its dependencies.
- Swift 6 strict concurrency, default actor isolation = MainActor (set in project.yml). Mark pure helpers `nonisolated` when they must run off the main actor.
- No force-unwraps outside tests.
- No new third-party dependency without asking Florian (KeyboardShortcuts is pre-approved).
- Don't invent features outside the spec. If unclear, ask and pick the simplest option meanwhile.
- Never edit the `.xcodeproj`: change `project.yml` and run `xcodegen generate`.

## Building

Needs macOS 26 + Xcode 26 (Florian's Mac). A Linux container cannot build this app.

```sh
scripts/build.sh test
```

## Layout

See SPEC.md section 5.1. Modules live in `Nib/Modules/<Name>/`, never import each other, and talk through `EventBus` and the shared services in `Nib/Core/`.
