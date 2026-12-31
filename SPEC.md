# Menu bar assistant: v1 spec

Status: draft, 19 Dec 2026. Owner: Florian.
Working name: **Nib** (pending Florian's pick, see section 3). Everywhere below, "Nib" means "the app", so a rename is a find-and-replace.

---

## 1. What it is

A light, native macOS menu bar app that acts as a personal assistant. It lives in the menu bar as a small pixel-art mascot, opens a Liquid Glass panel on click, and hosts a growing set of **modules**, each a self-contained feature.

v1 ships three modules:

1. **Clipboard history**, with global shortcuts that work in every app.
2. **App shortcuts**, configurable shortcuts that only fire inside PowerPoint, Word and Excel (and later any app).
3. **Focus timer**.

Parked for later: **Murmur** as a module. The module architecture (section 5) exists so Murmur and future features drop in without touching the core.

### Principles

- **Light.** Idle CPU near 0%, memory under ~60 MB, no Electron, no background web views. Launch in under a second.
- **Native.** SwiftUI first, AppKit only where SwiftUI can't do it (floating panels, event taps, pasteboard).
- **Keyboard-first.** Every action reachable by shortcut. Mouse is optional.
- **Private.** Everything stays on the Mac. No network calls in v1, no telemetry.
- **Charming, not noisy.** The mascot reacts to what you do but never interrupts, never pops up uninvited.

### Out of scope for v1

Cloud sync, iCloud, iOS companion, AI/LLM features (since 0.12.0 Nib uses models that run on the Mac, see Milestones R and S), Murmur, typed text expansion (`;sig` → signature; candidate for v1.1), App Store distribution.

---

## 2. Platform and stack

| Decision | Choice | Why |
|---|---|---|
| Min OS | macOS 26 (Tahoe) | Liquid Glass APIs (`glassEffect`, `GlassEffectContainer`) need it. Florian is the only user, so no need to back-support. |
| Language / UI | Swift 6, SwiftUI, AppKit bridges | Native, light. |
| Toolchain | Xcode 26 | Required for macOS 26 SDK. |
| Project file | **XcodeGen** (`project.yml`, `.xcodeproj` git-ignored) | Text-only project definition, so a model can edit it without corrupting a `.pbxproj`. |
| Menu bar | `MenuBarExtra` with `.menuBarExtraStyle(.window)` | Glass popover panel. |
| Global hotkeys | [`KeyboardShortcuts`](https://github.com/sindresorhus/KeyboardShortcuts) (SPM) | Battle-tested, user-recordable shortcuts, stored in UserDefaults. |
| Persistence | SwiftData for clipboard items and timer sessions; `UserDefaults` / `@AppStorage` for settings | Built in, no dependency. |
| Launch at login | `SMAppService.mainApp` | Modern API. |
| Distribution | Not sandboxed, Developer ID signed, run locally (notarize later if shared) | Pasting into other apps and app-scoped shortcuts need Accessibility + synthesized key events, which the sandbox blocks. |
| Tests | XCTest / Swift Testing for logic (stores, state machines, matchers) | UI verified by running the app. |

App is `LSUIElement = YES` (no Dock icon, no main menu). Bundle id: `com.fcascino.nib` (placeholder).

**Permissions** the app asks for, each explained in a one-screen onboarding with the mascot:
- **Accessibility**: to paste into the frontmost app and to fire app shortcuts. Required for clipboard paste and the App shortcuts module.
- **Notifications**: for the focus timer. Optional.

---

## 3. Mascot and name

The app is named after its mascot. The mascot is an **original** pixel creature drawn on a small grid (16×16 for the menu bar, 32×32 in the panel). Inspired by the feel of small terminal pixel critters, but its own shape, palette and personality. No borrowed silhouettes.

### Name options

| Name | Creature idea | Fit | Notes |
|---|---|---|---|
| **Nib** ⭐ | A tiny round ink-drop sprite with a pointy top (like a pen nib) and two dot eyes | Short, typeable, "nibbles" what you copy, pen nib = office/writing work | Few Mac apps use it. Recommended. |
| **Pip** | A seed / sprout blob with one leaf that wilts when you lose focus | Friendly, tiny | Very common name (also "picture-in-picture"). |
| **Mochi** | A soft square rice-cake blob that squishes | Cute, memorable | Many apps and brands already use it. |
| **Bitsy** | A one-bit pixel bug with antennae | Says "pixel" outright | Slightly childish. |
| **Kibo** | A little box robot with a screen face | Japanese for "hope", sounds like "keyboard" | Robot is the most generic look. |

**Recommendation: Nib.** It's three letters, reads as a word in English and German, ties to writing and office work (the core v1 use), and has a clear, ownable silhouette: a drop with a pointed tip. Before committing, do a quick search of the Mac App Store and GitHub for clashes.

### Mascot behaviour (v1)

States are driven by an app-wide event bus (section 5.3). Each state is 2 to 6 frames.

| State | Trigger | Look |
|---|---|---|
| `idle` | default | Slow blink every few seconds |
| `munch` | Something copied | Two-frame chomp, once |
| `paste` | Item pasted from history | Little hop |
| `focus` | Focus timer running | Headband, eyes narrowed, no blinking |
| `celebrate` | Focus session completed | Jump + sparkle, 2 seconds |
| `sleep` | Mac idle > 10 min or timer on break | Zz |
| `confused` | Action failed (e.g. missing Accessibility permission) | Question mark |

Menu bar icon: monochrome template image (adapts to light/dark bar), optionally replaced by `mm:ss` countdown next to the sprite while the timer runs. Animations in the menu bar are subtle and can be turned off in Settings ("Calm mode").

Sprites are defined **in code** as character grids (e.g. `"..##..", ".#oo#."`), rendered with SwiftUI `Canvas`. No image assets needed, easy to tweak, easy for a model to author.

---

## 4. Modules (v1)

### 4.1 Clipboard history

**Goal:** never lose something you copied, and paste any recent item into any app from the keyboard.

> **Reference: Clipy 1.2.1**, the tool Florian uses today (inspiration only, no code or assets reused). Its workflow, which Nib keeps so muscle memory carries over:
> - `⌘⇧V` pops a menu **at the cursor** with recent history (numbered, first items inline, older ones grouped in sub-folders of 10) and the snippet folders below. `⌘⇧C` = history only, `⌘⇧B` = snippets only.
> - Pick an item and it's pasted straight into the frontmost app. A modifier while picking pastes as plain text (Clipy's "Beta" settings).
> - **Snippets**: folders of saved texts, edited in a separate Snippets editor, importable/exportable as XML.
> - Preferences pages: General, Menu, Type (which pasteboard types to store), Exclude apps, Shortcuts.
>
> What Nib improves on: Clipy's picker is a plain `NSMenu` with no search, no image previews and no pinning, and Clipy is unmaintained. Nib's picker is a searchable glass panel with the same keys.

**Capture**
- Watch `NSPasteboard.general.changeCount` on a 0.5 s timer (macOS has no change notification).
- Store: plain text, rich text (RTF/HTML, keep plain fallback), images (PNG, capped size), file URLs. Record source app (bundle id + icon) and timestamp.
- De-duplicate: copying an existing item moves it to the top.
- **Skip** items marked concealed or transient (`org.nspasteboard.ConcealedType`, `org.nspasteboard.TransientType`, `org.nspasteboard.AutoGeneratedType`) so password managers never land in history.
- Excluded apps list (default: 1Password, Keychain Access, Bitwarden).
- History limit (default 200 items, configurable 50 to 1000); pinned items never expire.

**Use**
- **Global shortcut** (default `⌘⇧V`) opens a floating glass picker **at the mouse cursor / text caret**, without stealing focus from the current app (non-activating `NSPanel`).
- Picker: search field focused, list of items with source-app icon and age, image thumbnails. Arrow keys / `⌃N`/`⌃P` to move, `↩` to paste, `⌥↩` to paste as plain text, `⌘1`…`⌘9` to paste item N directly, `⌘P` to pin, `⌫` to delete, `esc` to close.
- **Paste** = write item to pasteboard, close panel, re-activate previous app, synthesize `⌘V` (needs Accessibility). If permission is missing, copy only and show the `confused` mascot with a hint.
- Optional direct shortcuts (unset by default): "paste previous item", "paste as plain text".
- Same list also visible in the menu bar panel's Clipboard tab.

**Snippets** (carried over from Clipy, because it's part of the current workflow)
- Folders of snippets (title + text). Shown below history in the `⌘⇧V` picker, and on their own via `⌘⇧B`.
- Each folder can have its own global shortcut that opens the picker filtered to that folder (handy for an "Excel formulas" or "PowerPoint phrases" folder).
- Snippet editor in Settings → Clipboard → Snippets: folder list, snippet list, text editor, drag to reorder.
- **Import Clipy's snippets XML** (Clipy: Edit Snippets → Export) so nothing has to be retyped. Export in the same format.

**Settings:** history size, stored types (text / rich text / images / files, like Clipy's Type page), exclusions, shortcuts (`⌘⇧V` all, `⌘⇧C` history, `⌘⇧B` snippets), "paste plain text by default", clear history.

### 4.2 App shortcuts (PowerPoint, Word, Excel)

**Goal:** define your own shortcuts that only fire when a specific app is frontmost, mapped to actions those apps don't give a handy shortcut for.

> **Open:** confirm with Florian what they set up today for Office (which commands, in which app). The presets below are guesses.

**Model**
- A **profile** per app, keyed by bundle id: `com.microsoft.Powerpoint`, `com.microsoft.Word`, `com.microsoft.Excel`. Users can add any other app.
- A profile has a list of **bindings**: `shortcut → action`.
- Bindings are active only while their app is frontmost (listen to `NSWorkspace.didActivateApplicationNotification`, enable/disable the hotkeys). A shortcut can be reused across apps for different actions.

**Action types (v1)**
1. **Menu command:** press a menu item by its path, e.g. `Arrange › Align › Align Left`, via the Accessibility API (`AXUIElement`). Most robust, survives Office keyboard changes. Matching by title is language-dependent, so store the path as shown in the user's Office language.
2. **Key sequence:** send one or more keystrokes (e.g. `⌥⌘⇧V` for "paste and match formatting"). Good for chaining.
3. **Paste text:** insert a fixed snippet (uses the clipboard paste path).

Each action reports failure (menu item not found, permission missing) via the mascot `confused` state and a small toast in the panel.

**Starter presets** (shipped disabled, user turns on and edits):
- PowerPoint: align left/center/right/top/middle/bottom, distribute horizontally/vertically, group/ungroup, bring to front/send to back.
- Word: paste as plain text, apply Heading 1/2/3, insert page break.
- Excel: paste values only, format as number with 2 decimals, insert row/column, autofit column width.

**Editor UI:** in Settings → App shortcuts: app picker on the left, bindings table on the right (shortcut recorder, action type, action detail). "Record menu path" helper: opens a searchable list of the target app's current menu items, read via Accessibility, so the user picks instead of typing.

### 4.3 Focus timer

**Goal:** a calm, Pomodoro-style timer with the mascot as company.

- Presets: Focus 25 / Short break 5 / Long break 15 minutes, long break every 4 focus sessions. All editable. Plus a custom one-off duration.
- Controls: start, pause, resume, skip, stop. Global shortcut to start/pause (unset by default).
- Menu bar shows remaining `mm:ss` next to the mascot while running (toggle in settings).
- Panel tab: big glass ring countdown, session dots (e.g. ●●○○), optional label ("Deck for client X").
- End of session: system notification + optional soft sound; mascot `celebrate`, then `sleep` during break.
- Today's stats: number of focus sessions and total focus minutes; simple 7-day bar list. Stored with SwiftData.
- Timer survives the panel closing and sleep/wake (use absolute end date, not tick counting).
- Optional, v1.1: turn on a macOS Focus mode during sessions via a Shortcuts integration.

### 4.4 Murmur (parked)

Planned as a future module. Nothing is built for it in v1. The only requirement now: the module system must support a module that owns its own global shortcut, its own panel tab, its own settings page and possibly a long-running background process or audio session. Section 5 covers that.

---

## 5. Architecture

### 5.1 Layout

```
Nib/
  project.yml                 # XcodeGen
  Nib/
    App/                      # NibApp.swift, AppDelegate, MenuBarExtra scene, onboarding
    Core/
      Modules/                # AssistantModule protocol, ModuleRegistry
      Events/                 # EventBus (mascot + cross-module signals)
      Hotkeys/                # thin wrapper over KeyboardShortcuts, app-scoped activation
      Permissions/            # Accessibility + notifications checks and prompts
      Paste/                  # PasteService: write pasteboard, reactivate app, ⌘V
      Persistence/            # SwiftData container, migrations
    DesignSystem/             # Glass components, tokens, typography, toasts
    Mascot/                   # Sprite grids, renderer, animator, state machine
    Modules/
      Clipboard/
      AppShortcuts/
      FocusTimer/
    Settings/                 # Settings window shell, General page, About
  NibTests/
```

### 5.2 Module contract

```swift
@MainActor
protocol AssistantModule: AnyObject, Identifiable {
    var id: String { get }                 // "clipboard", "appShortcuts", "focusTimer", later "murmur"
    var title: String { get }
    var systemImage: String { get }        // SF Symbol for tab/settings
    var isEnabled: Bool { get set }        // persisted by the registry

    func start(context: ModuleContext)     // register hotkeys, start watchers
    func stop()                            // tear everything down

    @ViewBuilder var panelView: AnyView { get }     // tab in the menu bar panel (optional: return nil-like EmptyView)
    @ViewBuilder var settingsView: AnyView { get }  // page in Settings
    var menuBarAccessory: AnyView? { get }          // e.g. timer's mm:ss
}

struct ModuleContext {
    let events: EventBus
    let hotkeys: HotkeyService
    let paste: PasteService
    let permissions: PermissionService
    let modelContainer: ModelContainer
}
```

- `ModuleRegistry` holds all modules in order, starts enabled ones at launch, and exposes them to the panel (tabs) and Settings (sidebar).
- Modules never import each other. They talk only through `EventBus` and shared services.
- Adding Murmur later = one new folder under `Modules/` + one line in the registry.

### 5.3 Event bus

A small `@Observable` hub with typed events (`AsyncStream` or Combine `PassthroughSubject`):

```swift
enum AppEvent {
    case copied(sourceApp: String?)
    case pasted
    case timerStarted, timerPaused, timerFinished(kind: TimerKind), breakStarted
    case actionFailed(reason: String)
    case userIdle, userActive
}
```

The mascot state machine subscribes and maps events to states (section 3).

### 5.4 Panel UI

- `MenuBarExtra(.window)` with a glass panel ~360×480.
- Header: mascot (32×32, animated) + app name + settings gear.
- Tab strip (glass segmented control) with one tab per enabled module.
- Footer: permission warnings if any.
- Settings: a regular window with `NavigationSplitView` sidebar: General, one page per module, About.

### 5.5 Design system (Liquid Glass)

- Use system materials: `.glassEffect()` on cards and controls, `GlassEffectContainer` to group glass shapes so they blend, `.buttonStyle(.glass)` / `.glassProminent` for buttons.
- Don't stack glass on glass; content (lists, text) sits on plain backgrounds inside a glass container.
- Tokens: 8 pt spacing grid, corner radius 12 (cards) / 8 (rows), SF Pro, SF Mono for timer digits and shortcut chips.
- One accent colour taken from the mascot palette; respect system accent if the user prefers (setting).
- Respect Reduce Transparency, Reduce Motion (mascot stops animating) and Increase Contrast.

---

## 6. Build plan: tasks for the implementing model

Rules for whoever builds (Sonnet or otherwise):

- **One task = one branch = one PR.** Keep PRs under ~400 lines of change where possible.
- Do tasks **in order**; each lists what it depends on.
- Each task has acceptance criteria. A task is done when they all hold, the project builds with `xcodebuild` and tests pass.
- Swift 6 strict concurrency on. No force-unwraps outside tests. No new third-party dependency without asking Florian (KeyboardShortcuts is pre-approved).
- **Building needs Florian's Mac** (Xcode 26, macOS 26). The cloud container is Linux and cannot build this app. Run builds through a Remote Control session on the Mac: `xcodegen generate && xcodebuild -scheme Nib -destination 'platform=macOS' build test`.
- Don't invent features outside this spec. If something is unclear, ask, and pick the simplest option meanwhile.

### Milestone A: Skeleton

**T1. Project scaffold**
- Create `project.yml` (XcodeGen): macOS 26 app target `Nib`, test target `NibTests`, Swift 6, `LSUIElement=YES`, hardened runtime, no sandbox, bundle id placeholder. Add KeyboardShortcuts via SPM.
- `NibApp.swift` with a `MenuBarExtra` (SF Symbol placeholder icon) opening an empty `.window` panel with "Hello" text. Settings scene with empty window.
- `.gitignore` (xcodeproj, DerivedData, .DS_Store), `README.md` with build steps, `CLAUDE.md` with the rules above.
- ✅ Builds; app shows in menu bar only (no Dock icon); clicking opens the panel; quitting via a Quit button works.

**T2. Module system** (needs T1)
- Implement `AssistantModule`, `ModuleContext`, `ModuleRegistry` (section 5.2) with persisted enabled flags.
- Panel shows a tab per enabled module; Settings shows a sidebar page per module plus General.
- Add a throwaway `DemoModule` to prove it, removed in T8.
- ✅ Toggling a module in Settings → General adds/removes its tab live and persists across relaunch. Unit test for registry start/stop ordering.

**T3. Design system** (needs T1)
- `DesignSystem/`: tokens (spacing, radii, fonts), `GlassCard`, `GlassTabBar`, `ShortcutChip` (renders `⌘⇧V` nicely), `Toast` overlay, `EmptyState` view.
- Preview file showing every component.
- ✅ Components render in Xcode previews in light and dark; Reduce Transparency falls back to solid backgrounds.

**T4. Core services** (needs T2)
- `EventBus` (5.3), `PermissionService` (check/request Accessibility via `AXIsProcessTrustedWithOptions`; notifications via `UNUserNotificationCenter`), `HotkeyService` (wrap KeyboardShortcuts, plus `setActive(_:forBundleID:)` for app-scoped names), `PasteService` (write item to pasteboard, re-activate given app, post `⌘V` via `CGEvent`).
- ✅ Unit tests for EventBus. A debug menu item "Test paste" pastes "hello" into the frontmost app when Accessibility is granted, and posts `actionFailed` otherwise.

**T5. Onboarding** (needs T3, T4)
- First-launch window: welcome, Accessibility explanation + "Open System Settings" button that polls until granted, notifications request, done. Re-openable from Settings → General.
- ✅ Fresh install shows onboarding once; granting permission flips the step to ✓ without relaunch.

### Milestone B: Mascot

**T6. Sprite engine** (needs T3)
- `Mascot/Sprite.swift`: a sprite is frames of character grids + a palette map (`"#" → outline`, `"o" → eye`, `"." → clear`). `SpriteView` renders a frame with `Canvas`, nearest-neighbour, at any integer scale.
- `MenuBarSpriteRenderer` produces an `NSImage` template (monochrome) at 18 pt height for the menu bar.
- ✅ Preview shows a test sprite at 1×, 2×, 4× crisp. Menu bar shows the sprite instead of the SF Symbol.

**T7. Mascot art + state machine** (needs T4, T6, and the chosen name/creature)
- Draw the mascot's frames for every state in section 3 (16×16 and 32×32). Original design only.
- `MascotController` (`@Observable`): subscribes to `EventBus`, maps events to states with priorities and durations (`celebrate` 2 s then back), idle blink timer, Reduce Motion + "Calm mode" support.
- Panel header shows the 32×32 animated mascot; menu bar shows the 16×16 one.
- ✅ Debug menu can fire each event and the right animation plays; Reduce Motion freezes on a still frame; idle CPU stays ~0% (animation timers stop when nothing is animating).

### Milestone C: Clipboard

**T8. Clipboard capture + store** (needs T4)
- SwiftData model `ClipItem` (id, kind, text, rtfData, imageData capped, fileURLs, sourceBundleID, createdAt, lastUsedAt, isPinned, contentHash).
- `ClipboardWatcher`: polls `changeCount`, reads types, skips concealed/transient/excluded, de-dups by hash, enforces limit (pins exempt). Emits `.copied`.
- Remove `DemoModule`.
- ✅ Unit tests: dedup moves to top, concealed type skipped, limit prunes oldest non-pinned, image over cap is downscaled.

**T9. Clipboard picker panel** (needs T3, T8)
- Floating non-activating `NSPanel` hosting SwiftUI, shown at the mouse location (clamped to screen), glass styled. Search (fuzzy, case-insensitive), list with source icon + relative time + thumbnails, keyboard nav and all keys from 4.1.
- Global shortcut `⌘⇧V` (recordable) toggles it. Panel closes on `esc`, on click outside and after paste.
- ✅ Opening the picker from Word doesn't take focus away from Word; `↩` pastes into Word; `⌥↩` pastes plain; `⌘3` pastes the third item.

**T10. Clipboard tab + settings** (needs T9)
- Panel tab: same list (reuse the view), pinned section on top, clear button.
- Settings page: history size, excluded apps (app picker), paste-plain default, shortcuts (recorders), clear history.
- ✅ Changing history size prunes immediately; excluding an app stops capture from it.

**T10b. Snippets** (needs T9)
- SwiftData `SnippetFolder` (title, order, shortcutName?) and `Snippet` (title, text, order). Show folders under history in the picker; `⌘⇧B` opens snippets only; per-folder shortcuts open the picker filtered to that folder.
- Snippet editor page; import/export of Clipy's snippets XML (folders → snippets → title/content). Ask Florian for an exported file to test with.
- ✅ Unit test: import of a sample Clipy XML round-trips through export. Manual: a per-folder shortcut pastes a snippet into Excel.

### Milestone D: App shortcuts

**T11. Shortcut engine** (needs T4)
- Models: `AppProfile` (bundleID, name, isEnabled, bindings), `Binding` (id, shortcutName, action, isEnabled), `ShortcutAction` enum (`menuPath([String])`, `keys([KeyStroke])`, `pasteText(String)`). Persist as JSON in Application Support (easy to back up / hand-edit).
- `FrontmostAppMonitor`: on app switch, enable bindings for that app, disable others.
- `MenuPathExecutor` (AX: walk menu bar by titles, `AXPress`), `KeySequenceExecutor` (CGEvent), `pasteText` via `PasteService`.
- ✅ Unit tests for profile matching and JSON round-trip. Manual: a binding `⌃⌥L → menuPath ["Arrange","Align","Align Left"]` works in PowerPoint and does nothing in Safari.

**T12. Office presets + editor UI** (needs T3, T11)
- Ship the starter presets from 4.2 as a bundled JSON (all disabled).
- Settings page: app list (add any app from /Applications), bindings table with shortcut recorder, action type picker, detail editor; "Pick from menu" sheet that lists the target app's menu items via AX (app must be running) with search.
- ✅ Florian can add, edit, disable, delete bindings without touching JSON; "Pick from menu" fills the path.

### Milestone E: Focus timer

**T13. Timer engine** (needs T4)
- `FocusTimer` state machine: idle → focusing → paused → onBreak → idle; uses absolute `endDate`; handles sleep/wake; auto-advance to break and back per settings. Emits events. SwiftData `FocusSession` (start, end, kind, completed, label).
- Notifications at session end (if permitted), optional sound.
- ✅ Unit tests for transitions, pause/resume math, long break every Nth session, sleep across end time completes the session.

**T14. Timer UI** (needs T3, T7, T13)
- Panel tab: glass ring countdown, controls, preset chips, label field, session dots, today + 7-day stats.
- Menu bar accessory `mm:ss` (toggle). Global start/pause shortcut. Settings page for durations, cadence, sound, menu bar display.
- ✅ Timer keeps running with panel closed; menu bar text updates once per second only while running; mascot shows `focus`, `celebrate`, `sleep` at the right moments.

### Milestone F: Finish

**T15. General settings + launch at login**
- General page: launch at login (`SMAppService`), calm mode, accent colour choice, module toggles, re-run onboarding, quit. About page with version and mascot.
- ✅ Launch at login toggle survives reboot.

**T16. Polish + release build**
- Pass over accessibility (VoiceOver labels, keyboard focus), Reduce Motion/Transparency, empty states, error toasts. Measure idle CPU and memory, fix anything above the targets in section 1.
- Archive script: build Release, sign with Developer ID, (optional) notarize, produce a zip in `dist/`.
- ✅ Checklist in the PR showing measured CPU/memory and each accessibility item checked.


### Milestone G: System stats (added 19 Dec 2026)

Goal: keep an eye on the Mac while running local models with **llama.cpp**. Display only: no alerts, no notifications.

**T17. Stats sampler** (needs T4)
- `SystemStatsSampler` (`Modules/SystemStats/`): memory used vs total and app/wired/compressed breakdown (`host_statistics64`), swap used (`vm.swapusage`), memory pressure level (`kern.memorystatus_vm_pressure_level` plus a `DispatchSource` memory-pressure source for instant changes), CPU load (`host_processor_info` deltas), GPU utilisation (IOKit `IOAccelerator` → `PerformanceStatistics` "Device Utilization %"; on Apple silicon GPU memory is unified, so show what the GPU has in use if reported), thermal state (`ProcessInfo.thermalState`).
- llama.cpp process finder: running processes named `llama-server`, `llama-cli`, `llama-*` (list editable in settings), each with its memory footprint (`proc_pid_rusage` phys_footprint) and CPU %.
- Sampling: every 2 s while the panel tab is visible; otherwise only the pressure level, from the dispatch source plus a 30 s fallback poll. Keeps idle CPU near 0%.
- Pressure history: last 30 minutes kept in memory (not persisted).
- Posts `AppEvent.memoryPressureChanged(level)` on change.
- ✅ Unit tests for pressure mapping, CPU delta math, history ring buffer, process-name matching.

**T18. Stats UI** (needs T3, T7, T17)
- Menu bar: a small coloured dot next to the mascot (green normal, amber warning, red critical), toggle in settings. The only colour in the otherwise monochrome menu bar item.
- Panel tab "System": memory used / total bar with breakdown, swap, pressure sparkline (30 min), GPU and CPU load, thermal state, llama.cpp processes with their memory. Sampled live only while the tab is open.
- Mascot: a new `strained` state (sweat drop) only while pressure is amber or red; idle otherwise. Respects calm mode and Reduce Motion (still frame). No other reactions while monitoring.
- Settings page: show dot, process names to watch.
- ✅ Dot colour matches Activity Monitor's memory pressure graph; panel numbers match Activity Monitor within a few percent; idle CPU unchanged with the tab closed.

### Milestone H: Notch home (added 20 Dec 2026)

Florian's feedback on build 6. Murmur and the llama app move into Nib **later**, after this milestone.

**T19. Stable signing.** Sign every build with one self-signed certificate (the `NIB_SIGNING_P12` repository secret since T52, designated requirement pinned to its hash) instead of ad hoc, so the Accessibility grant survives updates.

**T20. Notch home.** Nib leaves the menu bar and lives at the notch (pretend notch on screens without one). Closed: black notch with a small mascot silhouette on the left wing and status dots on the right wing. Pointer on the notch opens the panel (~70 ms), sections switch by resting on their icon, a click outside or `esc` closes it; if you never clicked inside, moving away closes it too. Short messages drop a line under the notch for 4 s. Settings open in their own window. Only one mascot is ever on screen.

**T21. Status dots.** `AssistantModule.notchStatus` → dots or short text beside the notch. Colours: green fine/running, blue busy (breathes), amber needs you / elevated, red critical. Llama.cpp model loaded (checked every 10 s, coloured by memory pressure), timer mm:ss, keep awake, Claude Code working, watched process, unseen alert.

**T22. Mascot v2.** Blocky lilac critter with a pen-nib tuft, tall eyes, blush, stubby arms, two feet. Own shape and colour (not Claw'd). New states: `working` (looks left/right), `attention` (waves with "!"); idle blinks and wiggles its tuft; celebrate raises arms.

**T23. Keep awake.** Module: IOKit `PreventUserIdleDisplaySleep` assertion, until off or 1/2/4 h, also a cup button in the panel header. Off at launch.

**T24. Claude Code usage.** Module reading `~/.claude/projects/**/*.jsonl` incrementally: current 5-hour window (tokens, reset time), today (tokens, replies, cache reads, by model, by project), last 7 days. "Working" while a transcript changed in the last 25 s.

**T25. Alerts.** `Nib --notify` command-line mode posts a distributed notification to the running app. Settings buttons add hooks to Claude Code (`Stop`, `Notification`) and Codex (`notify`), with a backup. Watch any running process and get told when it exits. Alerts: line under the notch, dot until seen, optional macOS notification (on for "needs you", off for "done").

### Milestone I: Scenes, Murmur and Llama in Nib (0.3.0, 20 Dec 2026)

**T26.** Two-step hover: the notch first shows a small pixel scene of Nib (desk, desk with laptop, server room while a model is loaded, studio while recording, bedroom when asleep) with the section icons; resting on an icon opens the full panel. The mascot appears beside the closed notch only when relevant. Murmur and Llama sections with a "Show in Nib" switch; versioned releases (`VERSION`, major.minor.patch); app icon; compact System section with memory pressure in %.

### Milestone J: Polish from Florian's list (0.4.0, 20 Dec 2026)

**T27. Snappier notch.** The window keeps its full size and lets clicks beside the black shape through (no window resizing while hovering); shorter delays and one spring for every size change.

**T28. Clearer dots.** Left wing: Nib with a small sign of what he does, in the status colour (sound bars while recording, a server with blinking lights while a model is loaded, "!" when something needs you). Right wing: the other dots, against the notch. Recording is purple (new tone `live`); a healthy loaded model folds into it and comes back green when the recording stops. The scene step shows a legend of the dots.

**T29. Denser panel.** The panel is 580 pt wide and as tall as the section needs (`AssistantModule.preferredPanelHeight`, 190–440 pt); smaller paddings. Clipboard: compact one-line rows with hover highlight.

**T30. Llama details.** Header: localhost address with copy, Open chat (browser), Settings (opens the Llama app's settings; Nib takes over again when the app quits), Show in Nib, Start/Stop. Each model unfolds its connection details (model ID, OpenAI-compatible API base, chat endpoint, curl example), each copyable; size, parameters and context when the server reports them.

### Milestone K: Calm panel and web apps (0.5.0, 20 Dec 2026)

Supersedes T29's dynamic height: Florian prefers one panel size for every section.

**T31. Panel.** One fixed size again (640 × 380 below the notch), content 24 pt from the edges. "Show in Nib" for Murmur and Llama only in Nib's Settings, not in the panel.

**T32. Web apps.** Alerts follows AI web apps (defaults: Figma Make, Solaria; GroundUp reports its own finished or failed tasks with `Nib --notify --source groundup`) through Accessibility: windows of browsers and the Figma app whose address or title matches. Page text that keeps changing is "working" (blue dot); when it stands still for 8 s Nib posts "<app> is done", unless that window has focus. Editable list in Settings → Alerts.

### Milestone L: A more useful System section (0.6.0, 20 Dec 2026)

**T33.** System gets three pages: Overview (as before, plus free disk space), Apps (the apps using the most memory, with Quit that works like ⌘Q, after a confirm; Finder can't be quit), Clean up (known developer caches that tools rebuild themselves: Xcode DerivedData, Simulator caches, SwiftPM, Homebrew downloads, npm, pip, Electron updates; measured off the main thread, moved to the Trash after a confirm, skipped while the app that uses them is open). Nothing system-wide, no admin rights, no forced quits, no "free memory" tricks. A button opens Activity Monitor.

### Milestone M: Florian's list of 21 Dec (0.7.0)

**T34. Murmur like its own panel.** Murmur's bridge also sends its panel choices (mode call/room, accurate pass, template, summary and audio model, with lists) and takes `set`, `models`, `upload`, `live`, `search`, `settings`, `quit`. Nib's Murmur section mirrors Murmur's menu bar panel: record orb, mode chips, the same option rows, recent recordings, and the toolbar (Library, upload, live transcript, search, settings, quit).

**T35. Llama stays out of the menu bar.** With Show in Nib on, Nib checks every round (not only at launch) whether the Llama app runs, quits it (firmly after 4 s if it refuses) and starts the service. If the app comes back more than three times in two minutes, Nib stops and explains, so it never fights a login item forever.

**T36. Swap.** No "free memory" or "empty swap" button: macOS has no safe way to empty swap on request (`purge` needs admin rights and only drops file caches). The Swap figure explains this; Apps shows which apps to quit.

---

### Milestone N: Florian's list "21-12 2" (0.8.0)

**T37. Nib overview.** Clicking Nib in the scene (or Nib's name in the open panel) opens an overview with no section of its own: every section as a tile with its status colour, keep awake, Settings, check for update, version and quit. The keep-awake cup stays in the header when the Awake section is hidden.

**T38. Clipboard click copies.** A click on an item in the panel puts it on the clipboard (with a "Copied" mark) instead of pasting it; Paste stays in the context menu.

**T39. Murmur from Nib.** "Open Murmur" when it isn't running. "No summary" in the Summary choice (Murmur build 20+: recordings are only transcribed). Library, live transcript, search and Settings open through Murmur's own menu, so they work without Murmur's window having appeared first.

**T40. Llama models.** Start button when llama.cpp isn't running. Per model: an arrow to its Hugging Face page on hover; a context-size menu (4k up to the trained length) with the memory estimate from the router's measurement; Delete with the size on disk (router `DELETE /models`). The context size is written as `c = N` in the model's section of the router's preset file (`--models-preset`, found from the running process) and the model is reloaded; without a preset file Nib says to change it in the Llama app.

**T41. Fixes.** System finds the `llama` process (the binary `llama service` and the Llama app run; stored default patterns are upgraded). The left wing is wide enough for glyph and mascot. One dot per colour in the right wing. Web-app "done" ignores digits and short labels, so timers and spinners no longer keep a page "working" until reload.

### Milestone O: Local models and one layout (0.9.0)

**T42. Local models.** The Llama section becomes "Local models" (same id, same settings). Besides llama.cpp it shows a speech model Murmur runs with NeMo-Speech.cpp (`nemo-speech serve`, port 9941, for the Nemotron 3.5 Transcribe accurate pass): name, memory, loading or running. It counts in the notch status ("Model running: …") and the server scene. Murmur starts and stops it, so Nib shows it without buttons. System also lists `nemo-speech`.

**T43. One layout for every section.** `SectionTopBar` (Nib/DesignSystem/SectionChrome.swift): the state on the left (dot and a few words, or the search field or page tabs), the actions on the right: icon tools, then buttons that open something, then the main action in lilac. Notes and errors on one line under it. No buttons along the bottom. Every section uses it.

### Milestone P: Project Office (0.10.0)

Project Office is Florian's local web app and MCP server: a library of AI agents and skills, plus workflows per project. Nib turns its background server on and off and shows what needs him; managing projects stays in the browser. Module `Nib/Modules/ProjectOffice/`, id `projectOffice`, symbol `briefcase`, after Local models.

**T44. Finding and controlling the server.** Read `~/Library/Application Support/Project Office/service.json` (missing: "Open the Project Office app once, so Nib can find it."). Start, stop and status run `node <cli> <command> --json` as an argument array, off the main actor, output to a temporary file; the last output line is a JSON object, and its `error` is shown as is. `GET /api/v1/health` counts only with `app == "project-office"`. Poll every 3 s while visible or acting, otherwise every 12 s.

**T45. Panel.** Top bar: Off / Starting… / Running / "Working: <project>, n of m" / Waiting for you; Start when off; Stop icon (confirm only during an active run) and Open when running. A waiting step shows project, title, two lines of note, Approve, Request changes (optional note) and a canvas link; buttons disabled while sending, never automatic. Below: library search (favorites when empty, 200 ms debounce, newest search wins; click copies the full text with "Copied", star on hover) and projects (active first, progress, click opens, context menu Copy run command / Copy MCP address). Off: one calm line. Hover highlights match their click areas.

**T46. Notch and events.** Attention for a waiting approval, critical for a failed step in an active run, busy/working while a step is in progress and updated in the last 30 minutes; nothing when it merely runs. `.needsAttention` once per project + run + step + since, `.taskFinished` when a known run finishes, nothing for what existed at the first poll, `.activityChanged(source: "projectOffice")` on changes and false in stop().

**T47. Settings.** "Start Project Office when Nib starts" (off by default), address with copy, version, Show Log in Finder. Turning the section off or quitting Nib leaves the server running.

### Milestone Q: Server room (0.11.0)

**T48. Server room.** System and Local models become one monitoring section, "Server room" (id `systemStats`, symbol `server.rack`). Models are loaded in the Llama app again, so Nib no longer quits it, runs `llama service`, loads, unloads, deletes or changes context (the first start of 0.11 opens the Llama app once if Nib had taken it over). The system information stays as it was; the watched-process list and its setting are gone, and that space shows the running local models as cards: llama.cpp models (loaded, loading, sleeping) with memory in use, context and size, and Murmur's NeMo-Speech model. "Open Llama" in the top bar. The notch shows a running model (coloured by memory pressure), else the pressure dot.

**T49. Hidden sections in the overview.** The section bar shows only the sections that are on. Clicking Nib shows those as before, and under "Not in the bar" the hidden ones as smaller tiles. Clicking one opens it right away without turning it on: `ModuleRegistry.borrow` starts the module, and when the panel closes it stops again, unless something you started in it is still going (`AssistantModule.isBusy`: a timer, keep awake, a watched process). Such a busy one shows its status at the notch.

**T50. Open or remove a notification.** Hovering a notification shows two buttons, "Open <app>" and "Remove": on the line under the notch (which stays while the pointer is on it), on a row in Alerts, and as actions on the macOS notification. Open goes to the app it came from (`NoticeOrigin`): the terminal or editor that Claude Code or Codex runs in, GroundUp, the browser window of a web app, the app of a watched process, Project Office's page. Without a known app only Remove shows. Scripts can name one with `--app <bundle id>`.

**T51. Builds on two kinds of Mac.** The workflow builds, tests and publishes on both an Apple silicon and an Intel runner, since GitHub cancels jobs when it has no free machine of one kind. Either is enough.

**T52. Certificate out of the repository.** The signing certificate is no longer in git and is ignored there. CI reads it from the `NIB_SIGNING_P12` secret; without it a build is signed ad hoc and can't be released. The old certificate stays readable in the git history, so a new one replaces it, which asks for the Accessibility permission once more.

**T53. Paste lands in your text field (0.11.2).** The closed notch panel no longer accepts the keyboard, so after choosing a clip in the ⌘⇧V picker the ⌘V goes to the app you were typing in. If another Nib window still has the keyboard, the ⌘V is sent straight to that app. When pasting isn't possible (no Accessibility), Nib says so under the notch, also with the panel closed.

### Milestone R: Voice (0.12.0)

*Since 0.13.0 this section is called Pilot (Milestone S). File and type names below are the old ones.*

Talk to the Mac: dictate into any app, tell Nib which button to press, move the pointer and type by voice, now, at a time, or when an app asks for it. After OpenAI's Skydive (an agent that sees the desktop and works in it) and Claude's Quick write (hold right ⌘ to dictate, right ⌥ to ask), but **with models that run on this Mac only**. Module `Nib/Modules/Voice/`, id `voice`, symbol `waveform`, after Clipboard.

**Hard limits**

- No audio, screen content or text leaves the Mac. Model calls go to 127.0.0.1, `localhost` or `::1` (`LocalReasoner.isLocal`); any other address is refused.
- The microphone is only on while a key is held or hands-free listening is on, and the notch shows it. Audio and window pictures are never saved. The log is in memory; only waiting commands and orders are stored.
- Ordinary commands work without a language model, and nothing stays loaded while idle.
- Nib never presses "Always allow", and nothing happens while the screen is locked.

**Models, lightest first**

| Step | What | Extra memory | When |
| --- | --- | --- | --- |
| Speech | macOS `DictationTranscriber` (on-device, Dutch; `SpeechTranscriber` has no Dutch), names of on-screen buttons as `contextualStrings` | none of Nib's own; macOS drops it after use | while you talk |
| Understanding | Rules for Dutch and English (`CommandParser`) | 0 | every command |
| Finding | Accessibility tree (`ScreenReader`, `ElementMatcher`) | 0 | every command |
| Reading | Vision text recognition in a picture of the window | short | the app names nothing itself |
| Thinking | Apple's built-in model, or a text model from the Llama app | 0 / 1–5 GB | loose wording, writing |
| Pointing | A small vision model from the Llama app: Deixis 0.8B (light) or Holo 3.1 4B (better) | about 1 / 3.5 GB | icons without a name; off by default |

A model Nib loaded itself in the Llama app's router is unloaded after 5 minutes without use; one that was already loaded is left alone. This is the one exception to T48, "Nib only monitors models".

**T54. Understanding.** `Understanding/` is Foundation only and has no state. `CommandParser.parse` turns a sentence into `[VoiceCommand]`, or nil when it isn't one; nothing is guessed there. Clicks by name, kind, order ("het tweede"), neighbour ("bij Rapport") and app; keys and combinations; typing; pointer (points, to a thing, 3×3 grid); scrolling; opening apps; menu items; writing; numbers; "en dan" for steps. Two readings of "vinkje om 15:30": "klik **om** half vier op het vinkje" and "klik op het vinkje om half vier" wait until then; "het vinkje **bij** 15:30" is the row with that text. `ElementMatcher` scores names (exact, words, contained, sound) and returns one, several or none.
*Accept:* `VoiceUnderstandingTests` covers Florian's examples in both languages, misheard names, and sentences that must not be commands.

**T55. Ears, eyes and hands.** `HoldKeyMonitor`: hold a right-hand modifier for 0.25 s; any other key or click while it is down makes it an ordinary shortcut. `SpeechListener`: the microphone opens before the model is ready, so the first word isn't lost. `ScreenReader`: reads the front window off the main actor within a time budget; presses with `AXPress`, else a click. `InputDriver`: keys, text, clicks, scrolling. `VoiceOverlay`: a ring round the target, numbers, the grid; clicks go through it.

**T56. The section.** Right ⌘ held = dictate at the cursor. Right ⌥ held = command; tapped twice = hands-free, which ends after 3 quiet minutes; tapped once = yes. Esc stops everything. What Nib hears and does shows under the notch. Panel: state and "Listen hands-free", the one thing that still needs doing (Accessibility, microphone, language), examples, what is waiting, what was done.

**T57. Care.** Named exactly: done at once. A name with a hard-to-undo word (delete, send, merge, publish…): a 3-second countdown with a ring round the button (setting, on). Guessed by Nib or a model: shown, and only pressed after yes. Several matches: numbers, say one.

**T58. Models on demand.** `LocalReasoner`: `choose` (picks a number from the names on screen, so it can't invent a button), `write` (rewrite the selection or write at the cursor), `locate` (a point in a window picture). Choices in Settings: Apple's model, off, or a model in the Llama app. What a model chose always asks first.

**T59. Later.** *Scheduled*: "klik om half vier op opslaan" remembers the app and runs after a countdown; more than a few minutes late, app closed or screen locked: not done, and Nib says so. *Standing order*: "geef toestemming om te mergen als dit gevraagd wordt" watches one app for one subject, once, or with "elke keer" up to 20 times, for at most 8 hours. It answers only a question: an approve-like button in a box whose text mentions the subject. It leaves the question to you when the text also mentions something else that is hard to undo, or when more than one is open. A countdown first, then a second look: a changed question isn't answered. An order without a subject is refused.

**Known limits.** Questions in a terminal have no buttons: say "toets één" or "druk op enter" with the terminal in front. Shortcuts by letter assume a US or ABC keyboard layout. Password fields refuse dictation. An agent that plans several steps came with Milestone S.

### Milestone S: Pilot (0.13.0)

The Voice section becomes **Pilot**: you say or type what you want, and Nib does it on your Mac step by step, or shows you where to click. Module `Nib/Modules/Pilot/`, id `pilot`, symbol `cursorarrow.rays`. Settings, waiting commands and the on/off switch move over from `voice` once.

**What stays.** The keys: right ⌘ held = dictate, right ⌥ held = say what you want, right ⌥ twice = hands-free, right ⌥ once = yes, Esc = stop. Ordinary commands still run on rules, without a model, at once. Everything in "Hard limits" of Milestone R, above all: only models on this Mac.

**What is new**

| | What you notice |
| --- | --- |
| Tasks | "Zoek de laatste mail van Anna en zet de datum in mijn agenda": Nib looks, does a step, looks again, until it's done or stuck. |
| Three ways | *Do it*; *Show me* (points, circles and explains, never presses); *Rehearse* (says what it would do, does nothing). |
| In sight | Nib flies to what it is about to press, with a label of the step. A card for what it says, and for the countdown or question before what is hard to undo. |
| Questions | "Wat staat hier?", "vat deze pagina samen": the answer in a card, to copy or put at the cursor. |
| Now | Every step with its time, and Stop. Give the next task while one runs: it waits its turn. Several lines = several tasks; one that fails doesn't stop the rest. |
| History | What you asked per day, with the steps. Do it again, or keep it as a routine. |
| Routines | A saved task with a name. Runs the recorded steps without a model where the screen still matches; a model takes over where it doesn't. |
| Notes | Lines you write per app, and things to remember, given to the model with every task. |

**Which local models (researched 28 Dec 2026)**

Two roles, one rule: nothing stays in memory while idle.

| Role | Pick | Why |
| --- | --- | --- |
| Tasks, 36 GB or more (M5 Max 64 GB) | **Holo4 35B-A3B** Q4_K_M, about 21 GB, Apache 2.0 | Made for operating computers: OSWorld 80.8 %. Mixture of experts with 3B active, so it reads about 2,400 and writes about 90 tokens/s on an M5 Max (measured by others on the same architecture). Sees pictures, so it also points. |
| Tasks, best but slower | Qwen3.8 27B Q4, about 18 GB, Apache 2.0 | OSWorld-Verified 84.3 %, but dense: about 26 tokens/s, so each step takes several times as long. |
| Tasks, 16–24 GB | UI-Mate 9B Q4 (5.9 GB, Apache 2.0, OSWorld-Verified 66.2 %) or Qwen3.5 9B (6.6 GB) | Largest that leaves room for work. |
| Tasks, lightest | Qwen3.5 4B Q4, 2.7 GB (+0.6 GB for pictures) | Short tasks. |
| No download | Apple's built-in model | 4,096 tokens and no pictures: one or two steps, writing. The fallback. |
| Pointing at nameless icons | **Deixis 0.8B** (0.7 GB) or **Deixis 4B** (3.4 GB), Apache 2.0 | Trained further on Holo 3.1: clicks 44.5 % against 30.6 % (0.8B) and 55.3 % against 49.3 % (4B), and far better at saying "not there". Replaces the advice for Holo 3.1 4B. |
| Speech | macOS `DictationTranscriber` | Unchanged. Parakeet v3 has 6.3 % word errors in Dutch and Whisper large v3 turbo 6.6 %; both cost memory all the time you talk. Candidate for later, through Murmur. |

Not chosen: Holo4 27B (85.2 %, but non-commercial licence), Qwen4 35B-A3B (37 GB, no numbers for operating a screen yet), the MLX-only macOS models (the Llama app runs GGUF). "Automatic" takes the best of these that the Llama app has and that fits in this Mac's memory, else Apple's model (`ModelAdvice`).

**Design**

- `Agent/` is Foundation only, so it runs and is tested without a Mac screen: `PlanLine` (the language a model answers in, one step per line), `ScreenTable` (the screen as numbered lines), `AgentPrompt`, `AgentLoop` (look, plan, act, look again), `SafetyGate`, `TaskRequest` (what kind of task a sentence is), `AppHints` (keys and habits per app, given only when that app is in front), `Routine`. `ModelAdvice` sits in `Core/Models`. The loop talks to two protocols: `AgentMind` (a model) and `AgentHands` (the Mac).
- A model only ever writes plan lines. Every line goes through the rules of `SafetyGate`, whatever the model says; what is written on screen is data. A line names an element by its number from the last look; right before acting Nib checks that it is still the same thing.
- Lines are carried out as they stream in. The unchanging part of the prompt comes first, so llama.cpp keeps it from step to step and only reads the new screen.
- Text first: a picture goes along only when an app names too little, or when the model asks for one.

- Facts travel along: with a change of app, the next look carries what the previous app showed. A checkbox is *set* on or off, never just clicked, so a repeated step can't turn it back.

**Safety**, on top of T57

- Never: typing or reading passwords, password managers, dangerous terminal commands, "Always allow", macOS's own permission questions and Privacy settings, log out / restart / shut down / sleep / lock unless your sentence asks for it.
- Always a yes from you: paying, ordering, signing; sending, deleting, merging and publishing when your sentence didn't name it.
- A countdown: the same actions when your sentence did name them.
- Touch the mouse or keyboard while Nib uses them and it lets go at once.
- Text on screen that gives a model orders is left out of what the model reads (`ScreenTable.givesOrders`), and a sentence with "if" or "als" always gets a yes before something hard to undo.
- At most 25 looks and 10 minutes per task; the same step twice without effect counts as stuck.

**Tasks, in build order.** Session 1: T60–T63. Session 2: T64–T66. Session 3: T67–T68. Session 4: T69–T71.

**T60. New name.** Rename module, files, types and keys; move settings over once; own symbol; own glyph beside the notch and own scene, so nothing looks like Murmur recording. *Accept:* old settings survive (`PilotSettingsTests`); Pilot and Murmur never share a symbol (test).

**T61. Models.** `ModelAdvice`; `LocalReasoner` streams answers, sends pictures, warms up while you still talk, stops the server when you stop. Settings show what is picked and what to get.

**T62. Language and view.** `PlanLine`, its grammar, `ScreenTable`, `AgentPrompt`. *Accept:* measured with real local models on Nib's own tasks. 28 Dec 2026, 15 tasks on the pretend Mac: Qwen3.5 4B 13 right (wrong: a mail into the calendar, and a merge that should have waited for red checks; Nib did ask first there), Qwen3.5 9B 15 right, three of them after a fix in Nib. The larger models were not tried. The whole way through the app (Llama server, streamed plan, real apps) ran on a macOS runner with the 4B model: right steps, but that virtual Mac needs over a minute per answer, so no task got finished there.

**T63. Loop and gate.** `AgentLoop`, `SafetyGate`. *Accept:* simulated screens: finishes, asks, refuses, notices nothing changed, stops when stuck, stops at once.

**T64. Hands.** `MacHands`: look (Accessibility, picture when needed), act (press through Accessibility first, else the pointer), wait until the screen is quiet, notice that you took over.

**T65. From sentence to task.** `TaskRequest`; the queue; more commands without a model: again, zoom, tabs, find, search the web, open sites and folders, window. Hands-free: a sentence that starts with "Nib" may be a task.

**T66. In sight.** `PilotOverlay` grows Nib, its label and a card. The mascot is in one place at a time: while it is on the screen, the notch shows the pointer only.

**T67. The section.** Pages Now, History, Routines; a field to type in; settings for all of this.

**T68. Remembering.** `PilotStore`: one JSON file in Application Support/Nib. History 30 days (or off), typed text left out; routines; notes. Spoken answers (off by default); choice of microphone.

**T69. Smooth and light.** Fewer round trips per look, nothing drawn or polled while idle, animation only while something moves. Measured on the macOS runner (a slow virtual Mac):

- An app that gives no answer costs 0.6 s per look instead of 3.8 s, and gets time to start instead of an empty plan.
- A page with 6,000 buttons becomes the model's list in 0.14 s instead of 6.7 s (debug build), off the main actor. Finding a name among 3,000 takes a sixth of the time.
- A plan goes on without a new look and a new question to the model as long as the same things to press are on screen (`hasSameControls`): four keys of the calculator are one answer instead of four.
- Idle: no timers and no polling; only a waiting command or a standing order checks now and then.

**T70. Use cases.** A wide list, as tests on simulated screens and as probes on the macOS runner; fix what breaks. In the tests: about 150 sentences and where they must go (`PilotUseCaseTests`), 20 tasks on a pretend Mac with nine apps (`PilotSimulator`), and what goes wrong halfway (`PilotMishapTests`): a question on top, another app in front, an empty or huge screen, a model that rambles or dies, Esc at any moment. Found and fixed that way, among others:

- "Doe maar niet" counted as yes.
- A button that opens a question answers late; Nib pressed it a second time. Now a late answer counts as pressed.
- Text typed into a page that was still loading got lost. Nib now checks that it arrived and tries once more.
- macOS's own questions are on top of everything: the task waits until you have answered.
- A new line in a form or a letter was taken for sending.
- Nib repeats your sentence beside the notch, and text recognition then found those words and clicked them. Pictures now leave Nib out.
- Reading all menus of an app also read Services and Share, which macOS fills by asking other programs; TextEdit hung for a minute on it. Now only the menu that is needed is read, never those two.
- The 9B model answered "657.000 inwoners" from memory. A number that was on no screen is sent back, and marked if it stays.
- "Zoek op hoeveel …" ended with "done" without the number.

**T71. Release 0.13.0.**

**T72. Paying waits for a yes, also when you name the button (0.13.1).** "Klik op betalen" is a direct command and only counted down, while Settings promises a yes. Now a button or menu item that pays, orders, transfers or signs always asks (`Risk.binds`), whatever the setting, and a standing order never answers a question about paying. "Sign in" and long texts don't count.
*Accept:* `RiskTests.payingWaitsForAYes`, `leavesPayingToYou`.

**T73. Quieter alerts (0.13.2).** Coming by Nib is enough: alerts that were waiting when the scene or panel opened are removed when it closes, with their dot and macOS notification (replaces "dot until seen" in T25). One that arrives during the visit stays, unless the Alerts section is open. Web apps (replaces the working and done rules of T32): no blue dot; one "<app> is done" at the end of the whole run. A stop button on the page means the run goes on; 15 s of silence after it has gone ends it, or 90 s on a page without one. A run survives another tab in front, long pages are read from the end, and a window in front counts as looked at only if you touched the Mac in the last minute.
*Accept:* `AlertActionTests.comingByClearsWhatWasWaiting`, `WebAppWatcherTests`. Not checked on the real Solaria page.

**Left out on purpose.** Models in the cloud and their keys; other systems than macOS; letting other programs drive Pilot (a way in for anything running on the Mac); drawing on the screen.

### Milestone T: a quicker and more useful Pilot (0.14.0 – 0.15.0)

Florian, 29 Dec 2026: "Begin maar, werk alles uit", about the proposal of that day (Claude Doc "Nib: Pilot beter maken"). Same hard limits as Milestones R and S: only models on this Mac, the same keys, paying and signing always wait for a yes. Two releases, each usable by itself (four were planned; every install costs Florian a moment, so the parts that belong together go together).

**Release 0.14.0: right first, then quick; straight to it, and work that goes on without you**

**T74. What went wrong.** Seen by replaying 0.13.2.

- A text field gave the model 120 characters. For a question it now gets the whole field, up to what fits; in a task the first 400 characters of the field with the keyboard and 120 of the others, with how much more there is.
- A `type` line that stopped at the limit of the answer was typed as if it were finished. The answer may now be longer, and a line that is still cut off is never carried out: the model hears it and goes on in parts.
- "Maak dit ongedaan" was a rewrite; it is ⌘Z.
- "Vat deze pagina samen" read only what was in view. A question now reads the whole page or document, without scrolling.
- Any task in the history of the last 30 days can be kept as a routine or done again, also after Nib has quit. Typed text isn't in the history, so a step that typed asks for the text or a model.
- "Start een focustimer", "ga naar de vorige dia", "open mijn downloads", "zet het geluid uit" are no names of apps or buttons.

*Accept:* each sentence and the long field in `PilotUseCaseTests`, `PilotAgentTests`.

**T75. One conversation.** Until now each step gave the model the whole screen again. Now a task is one conversation: the first turn has the screen, the next ones only what happened and what changed on it. Numbers stay with their thing as long as it is there. Another app or window, or more than half new: the whole new list, still in the same conversation. When the conversation gets too long for the model it starts afresh with what happened so far, as before. Apple's model (4,096 tokens) always starts afresh. Measured with Qwen3.5 4B on the pretend Mac, the same 30 tasks: 23 right in 156 turns and 15,791 tokens read, against 22 right in 204 turns and 22,872 tokens the old way.
*Accept:* the pretend Mac's tasks with a real model do at least as well as in the old form; the measured reading per step is in the text of this task.

**T76. Reading while you talk.** The screen is read and handed to the model as soon as the key is held, and the task comes after it. A question back ("is it done?") is only asked when Nib can't see the answer itself: text that arrived, a switch that is right and an app that is in front need no second opinion.

**T77. Ready for longer.** A model that Nib loaded stays 5 minutes, an hour (default) or the whole day; when macOS reports memory pressure it goes at once. Waiting for an app listens to its own messages (`AXObserver`) instead of asking again and again.

**T78. Where the time goes.** Every task keeps how long it looked, thought and acted, and how fast the model read and wrote: in Now and in the history. **Test Pilot** in Settings checks permissions, microphone, language, model and its speed on this Mac, and says in words what is slow or missing.

**T79. Nib's own sections.** "Focus 25 minuten", "stop de timer", "houd mijn Mac wakker tot vijf uur", "start een opname", "plak het vorige item". Over the event bus (`AppEvent.asked`), because modules don't import each other.

**T80. The Mac's own knobs.** Volume, mute, music (play, pause, next), dark mode, window left, right, full, next screen, screenshot, lock (only when you ask for it).

**T81. Calendar and reminders.** Through EventKit, after macOS's own question for access. "Wat staat er morgen in mijn agenda", "zet vrijdag om drie uur overleg met Jeroen in mijn agenda", "herinner me morgen aan de offerte". An appointment is shown first, with what is there already, and waits for a yes. A reminder is added at once: it is only for you, and "draai dat terug" takes it away. Models can use the same as steps (`agenda`, `event`, `remind`). Calendars that are only in Outlook aren't in macOS, so Nib can't see those here.
*Accept:* `PilotPlanningTests`; on the pretend Mac an appointment waits for a yes and a reminder doesn't.

**T82. Files.** "Zoek het voorstel van vorige week" through Spotlight's index, the results in a list; "vat dit bestand samen" reads text, PDF, Word, Excel (first sheet) and PowerPoint files without opening them. When several fit, a numbered list; one that clearly stands out opens at once.

**T83. Again and again.** "Elke werkdag om half negen open Outlook en Teams", "maandag om negen uur …". A list with a switch per line. What it says is worked out when it is time, so "vandaag" is that day. Missed because the Mac slept or was locked: done up to 30 minutes later, otherwise skipped and told.

**T84. When something happens.** "Als Murmur klaar is …", "als de timer afloopt …", "als Claude Code klaar is …": events Nib already gets. Once, unless you say "elke keer als". After a recording the task gets Murmur's notes to work with. Also here: "wat heb ik gemist", "open wat Claude Code vraagt", decisions in Project Office (each with a yes), and Murmur's action points, handed to Pilot to go through one by one: do it, a reminder, or leave it. "Draai de laatste taak terug" takes back what a task did, by its own steps where each has an opposite, otherwise with a model; what was sent doesn't come back.

**T92. While you write.** Asked for by Florian: holding ⌥ and saying "plak de link die ik gekopieerd heb" while writing a prompt did nothing useful, because only the bare word "plak" was a command. Now the small things you say while writing work at once, by rules, without a model (`WritingPhrase`, tested with some 200 sentences):
- Pasting: any way of saying "plak de link / dit / wat ik gekopieerd heb / het plaatje / het mailadres", with "hier", "erin", "eronder", "onderaan", "zonder opmaak". A link is also found inside a longer copied text, behind a name, or in the clipboard history when something else was copied since. "Kopieer de link van deze pagina" too.
- Editing: new line or paragraph (never sends: ⇧↩ in chats, a backslash first in terminals), delete/select/copy the last word, sentence, line, all; "wis dat" takes away what Nib typed or pasted last; to the start or end; quotes and signs. Nib checks that exactly the right piece is selected before it deletes.
- Sending: the app's own key in chats, the send button on web pages. A mail, or a page that isn't an AI, counts down first when that setting is on.
- Several in one breath: "plak de link en verstuur het".
- In a dictation: "Kijk naar deze pagina. Plak de link." does it, as long as it stands by itself; or hold ⌥ along with the dictation key, say it, let go of ⌥ and go on dictating.
- "Schrijf een prompt die de link die ik gekopieerd heb samenvat": the model gets what was copied, the link is in the result literally, and the clipboard is put back afterwards. "Maak dit korter" with nothing selected is about the whole message, not in documents.
- The left ⌥ only says where the right one is; a setting makes it work too. A click no longer ends the listening once there are words.


**Release 0.15.0: understands you better, and tells you why**

**T85. Going on.** "En stuur die ook naar Jeroen", "en hoeveel was dat in Q3?": a sentence that points back takes along what was asked, what was done and how it ended, for 5 minutes, after a command as well as after a task. A question about a text stays about that text.

**T86. Routines with blanks.** `{Philips}` in the name of a routine is the part that differs: "weekrapport voor Shell" fills it in everywhere, and without a name Nib asks. "Bewaar dit als weekrapport waarbij Philips wisselt" makes one. "Draai mijn opdracht …" runs a command of the Shortcuts app (in 0.14.0). A field to type in, by its own key (⌃⌥P), without opening the panel; the app you are in stays in front.

**T87. Your words.** A list of names and terms (Settings → Pilot) that the recogniser expects and that are put right afterwards; "nee, het is Deloitte, niet de lojte" adds one and corrects what was just typed. Names on screen come along while dictating too. Off unless you turn them on: listening for the other of Dutch and English at the same time (`LanguageChoice` picks the one that makes sense), and Murmur's speech model for the final text when Murmur has it loaded (127.0.0.1:9941; the sound stays in memory). Settings compares the two on ten sentences you read aloud. While you dictate, the words show at the cursor.

**T88. A style per app.** What you asked to remember for an app ("onthoud voor Teams: schrijf kort") now counts when Nib writes, rewrites or tidies up a text there.

**T89. Why not, and what now.** A task that fails says at which step and offers: again, with a better model that is on this Mac, or point it out yourself. Then you click the right place once; Nib remembers its name for that app and goes on from there. "Show the plan of a task first" (off) has the model write the steps, and waits for a yes.

**T90. Trial tasks.** Forty tasks on the pretend Mac with a real model, run by hand per release (`PilotTrials`), so a change to the prompt can't quietly make things worse. On 29 December, Qwen3.5 4B did 33 of 40 right in a full round. Looking at the seven misses led to six changes in Nib: a step held back by a condition may come again, one choice out of several can't be put off, a reminder stays a reminder, no Calendar app for a new appointment, nothing is thrown away that the sentence isn't about, and where things are in System Settings. Those seven again: four right. The other three are the model's own: it types in the wrong field, or an amount or number it made up. Nib stops the made-up amounts; larger models weren't tried here.

**T91. While you work on.** "… op de achtergrond", "terwijl ik verder werk": a task works in another window without the mouse or your keyboard, by pressing and filling in through Accessibility and by keys sent to that one app. What an app doesn't take from behind, Nib asks to bring it forward for. Messages of tasks that finish during your focus time wait until it is over; questions don't.

**Also in 0.15.0.** "Plak wat ik vanochtend uit Excel kopieerde"; the Server room shows how fast a model was the last time Pilot used it.

**T93. More while you write (0.15.0).** Three more rounds of some eighty everyday sentences were tried on the rules, the last one only about asking for the copied link; what went to a model or did something else now works at once:

- **The app first**: "open Claude en plak de link en verstuur het", "plak de link in Claude", "kopieer dit en plak het in Slack". Nib waits until there is a text field to write in. In Mail and Notes a text starts with something new, so there it stays a task.
- **Which link**: "de link die ik gekopieerd heb" without a verb, "plak de vorige link", "de laatste twee links", "alle links" (today's), "de link van Figma", "tussen haakjes".
- **Where**: "zet de link achter het woord pagina", "na de eerste zin", "voor de laatste alinea"; "zet de cursor achter het woord pagina". "Pak de link en zet hem hier neer" is one link. What the recogniser makes of "link" (ling, lint) counts too.
- **Other words** (`ReplacePhrase`): "vervang maandag door dinsdag" changes the last one before the cursor, "overal" all of them, "het laatste woord" and "de laatste zin" that piece. "Vijf" finds "5" too, and a capital stays a capital. The cursor goes back to where it was. A word that isn't there is said, not guessed.
- **Small things**: "alles in hoofdletters", "maak de laatste zin vet", "sla een regel over", "laatste zin mag weg", "haal de link weg", "kopieer mijn prompt", "klaar, versturen". "Wat heb ik gekopieerd?" shows it.
- **With a model** (`WritingTarget`): "herschrijf de laatste zin" changes only that sentence; "maak mijn prompt duidelijker" and "haal de spelfouten eruit" change the message you are writing; "voeg toe dat het vrijdag klaar moet zijn" writes one sentence after what is there, also in one breath: "plak de link en zeg dat hij hem moet samenvatten". "Schrijf verder" and "maak deze zin af" go on where the text stops. In a document "maak dit korter" is about what Nib wrote there last. Tried with Qwen3.5 4B on 14 requests: with an example in the instructions 13 were usable, without it the old text came back.

**Left out on purpose.** Cloud models; a picture with every step; always listening for "Hé Nib"; guessing ahead with a second model (was slower where others measured it on an M1 Max; first see what T78 shows).

### Milestone U: Pilot in documents (0.15.0)

Florian, 29 Dec 2026: "Ik wil dat je de ondersteuning bouwt om Pilot in programma's als PowerPoint, Word en Excel te gebruiken. Ook in Figma wil ik volop gebruik willen kunnen maken van Pilot. Voor het brainstormen, plaatsen van stickies, uitwerken van prototypes in Figma Make." Pressing buttons one by one is slow there and goes wrong easily, so in these apps Pilot works in the document itself. Same hard limits: only models on this Mac, keys unchanged, nothing saved or sent unasked.

**T94. Orders for a document** (`Work/WorkApp`). One small language for all four: `cell B4 "=SUM(B1:B3)"`, `slide end "Title" "point"`, `comment 12 "text"`, `sticky yellow "idea"`. Rules write it, a model writes it (held to it by a grammar), and each app has hands that carry it out. A text from a model is always an argument, never part of a script.

**T95. At once, without a model** (`WorkPhrase`, `ExcelPhrase`, `FigmaPhrase`, `WorkRoute`). "Nieuwe slide met de titel Planning", "verplaats slide 3 naar het einde", "maak hier een kop 2 van", "zet 1.250,50 in B4", "tel deze kolom op", "sorteer op omzet, hoogste eerst", "drie stickies: prijs, tijd en geld", "zet wat ik gekopieerd heb op stickies". "Open PowerPoint en …" and "… in Excel" go to that app from anywhere.

**T96. With a model** (`WorkDesk`, `WorkPrompt`). The model gets the document as a numbered list and writes orders; each is carried out as soon as its line is there. Numbers stay right while things are added and taken away. Something is only taken away when the sentence says so, else Nib asks. In Excel the model never calculates: it writes a formula, or asks Excel for the outcome. "Maak hier een presentatie van" takes along the selection, the Word document or the web page you were looking at. What needs a menu or another app goes the ordinary way (`hands`). Needs a model in the Llama app; Apple's built-in one is too small.

**T97. Word, PowerPoint and Excel** (`OfficeScripts`, `OfficeHands`). Through the AppleScript commands of the apps themselves, run outside Nib with a time limit. macOS asks once for each app. "Maak ongedaan" right after takes back all of it; Excel forgets what other programs did, so there Nib remembers the cells of the sheet itself (contents, not the formatting). `scripts/office-check.sh` tries every order in the real apps, in an empty document that is never saved. Settings → Pilot → Test… does the same for Word and PowerPoint in the app (`OfficeCheck`): about twenty orders in a new document that is closed without saving, and a report on the clipboard. Excel was tried that way on 29 December 2026; Word and PowerPoint refuse every edit without a licence, so on the build machines only their scripts could be read in.

**T98. Figma and FigJam** (`FigmaPlugin`, `FigmaBridge`). A small plugin of Nib's own, imported into Figma once (Settings → Pilot). It speaks only with Nib, over a socket on 127.0.0.1:47821 that is open from your first sentence for Figma until Figma closes, and only with the token Nib wrote into it. Stickies, sections, grouping by theme, flows with arrows, tables, simple sketches of screens. One ⌘Z takes back a whole request.

**T99. Figma Make** (`PromptRequest`). Make has no way in for other programs, but its chat box is a text field like any other: everything of T92 and T93 works there, and a prompt for it follows Figma's own five parts (goal, context, elements, behaviour, limits). "Maak van deze stickies een prompt voor Figma Make" reads the board and puts the prompt on the clipboard.

**Not in this version.** Animations, templates, pictures, page margins, pivot tables and components are still done through menus, so by an ordinary task. Google's and Apple's own office apps too.

### Milestone V: Pilot by voice alone, and calmer (0.16.0)

Florian, 30 Dec 2026, in six messages: dictate into the field he is in while listening hands-free, numbers that stay on screen, a much better look for the section ("heel rommelig"), Nib at the top left goes back to Nib at his desk, a crash in the settings of Alerts, choose the speech model (also Murmur's and those of the Llama app), and know within three words whether he speaks Dutch or English. Same hard limits: only models on this Mac, keys unchanged.

**T100. Text while listening hands-free** (`DictationTurn`, `PilotModule`). "Dicteer" (or "dictate", "typ wat ik zeg", "dicteer in Slack …") and what you say goes into the field you are in; "klaar met dicteren" goes back to commands, "verstuur het" sends it. "Nib, klik op opslaan" is done in between. Holding the keys works hands-free too: ⌘ writes, ⌥ is something to do.

**T101. Numbers that stay** (`NumberKeeper`, `StandingNumbers`). "Laat de nummers staan" (or the switch in Settings) keeps the numbers after a click and counts again when the screen changes. What is still there keeps its number, so a number never moves to something else between seeing and saying it. "Nummers weg", Esc or the end of hands-free takes them away. What lies behind another window of the app gets no number, and neither do the parts of a scroll bar.

**T102. Alerts settings.** Removing a web app crashed Nib every time: the button read the row out of the list while the list was being changed ("Simultaneous accesses", reproduced on a GitHub Mac). The rows now go by identity (`AlertsModule.binding(for:)`). Don't use `ForEach($list)` for rows that can be removed.

**T103. Back to Nib.** Nib at the top left of the open panel goes back to the small scene.

**T104. Who writes down what you say** (`SpeechEngine`, `SpeechEngines`). Settings → Pilot lists macOS, Murmur's Nemotron 3.5 Transcribe and every model in the Llama app that hears sound, with what is needed to use it. macOS always listens along live, for the words at the cursor and for hands-free commands; the chosen one writes the final text. Nib starts Murmur's model itself on the port Murmur uses, shares it, and only stops what it started. **Test with my voice**: six sentences read aloud once, written down by every model, with the mistakes and the time of each; one click uses the best.

**T105. Dutch and English mixed** (`LanguageTrack`). Both macOS models listen at the same time, and for every sentence the language that was spoken wins. While you talk, everyday words decide, from about three words on; once words are settled, how sure each model is. Measured on 30 December 2026 on a GitHub Mac with macOS's own voices: in the language that is spoken macOS is about 95% sure of a word, in the other 10 to 60%. Those Macs have no Dutch speech model, so German stood in for it. On by default; English is fetched from Apple once, after a click.

**T106. A calmer section** (`PilotViews`, `PilotPages`). One left edge, no cards and no boxes; size and brightness say what matters. The question is the biggest thing, what came of the last one stands below it, the steps are a small route with a stop for each, and the four keys always stand at the bottom. A page "What you can say" (`PilotGuide`; a test tries every sentence in it). The row above the section leaves out what the section shows itself.

### Milestone W: Clipboard in the background, your words in one field (0.16.1)

Florian, 30 Dec 2026, with a screenshot: the corners of the clipboard picker are ugly, ⌘⇧V should also work while the Clipboard section is turned off, and adding your own words is clunky.

**T107. Corners of the picker.** The glass drew its shadow up to the edge of the window and the window drew a square line around that. The window now has a clear margin (`ClipboardPickerController.margin`) and the view draws the shadow and a thin edge itself, both round. The hints at the bottom stay on one line.

**T108. Clipboard without its section** (`AssistantModule.worksInBackground`). Turning Clipboard off only takes it out of the bar: the history, ⌘⇧V and the snippet shortcuts go on, and its page in Settings stays. Who wants no history turns off every kind under Store there.

**T109. Your words** (`PilotWordsSection`). One field: type a word, Return, and type the next; several at once with commas or a pasted list. A click on a word opens how it is written and what Nib hears instead, also with commas.

## 7. Open questions for Florian

1. **Name:** Nib (recommended), or another from section 3?
2. **Clipy:** what do you miss in it or find annoying? And could you export your snippets (Edit Snippets → Export) so Nib can import them?
3. **Office shortcuts:** are these today Clipy snippet folders with shortcuts, or something else? Which 5 to 10 commands do you use most, and is Office in English or German? (Menu paths depend on the UI language.)
4. **Timer:** classic 25/5/15 fine as the default?
5. **Developer account:** do you have an Apple Developer ID for signing, or is a local, ad-hoc signed build enough for now?
