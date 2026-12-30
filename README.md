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

## Pilot

Say or type what you want; Nib does it on the Mac, or shows where to click. Simple commands run on rules. Tasks need a model that runs on this Mac: one from the Llama app (Settings → Pilot shows which fits) or Apple's built-in one. Nothing goes to another computer. Details: SPEC.md, Milestones S and T.

What it does without a model: pasting and editing while you write ("plak de link die ik gekopieerd heb", "vervang maandag door dinsdag", "wis de laatste zin", "verstuur"), buttons, keys, apps, windows, sound and music, the calendar and reminders of this Mac, files, commands of the Shortcuts app, and Nib's own sections. "Elke werkdag om negen uur …" repeats, "als Murmur klaar is …" waits for something to happen; both are listed in the section with a switch. **Test Pilot** in Settings tells what is missing or slow. ⌃⌥P opens a field to type in when you can't talk. "… op de achtergrond" leaves your screen alone.

Hands-free (right ⌥ twice): "dicteer" writes in the field you are in, "laat de nummers staan" keeps a number on every button. Dutch and English can be mixed: both macOS models listen, and each sentence is kept in the language it was spoken in. Settings → Pilot also lets Murmur's speech model or one from the Llama app write down what you say, with a test that compares them on your own voice. Details: SPEC.md, Milestone V.

In Word, PowerPoint, Excel, Figma and FigJam Pilot works in the document itself: "maak vijf slides over …", "zet opmerkingen waar het onduidelijk is", "sorteer op omzet", "tien ideeën op stickies". Figma needs Nib's own plugin, added once from Settings → Pilot. Details: SPEC.md, Milestone U.

## Permissions

- **Accessibility**: to paste into other apps and run app shortcuts.
- **Microphone** (Pilot): only on while you hold a key or listen hands-free. Speech is understood on this Mac.
- **Screen recording** (Pilot, optional): to look at apps that don't name their buttons.
- **Calendars** and **Reminders** (Pilot, optional): asked the first time you ask for them.
- **Automation** of System Events and Finder (Pilot, optional): dark mode, and the file you selected. Of Word, PowerPoint and Excel: to work in your document, asked once for each app.
- **Notifications** (optional): focus timer alerts.

## Measuring idle cost

```sh
scripts/measure.sh 60   # average/peak CPU and memory of the running app
```

## Data

- Clipboard history, snippets and focus sessions: `~/Library/Application Support/Nib/Nib.store` (SwiftData)
- App shortcuts: `~/Library/Application Support/Nib/app-shortcuts.json` (hand-editable)
- Pilot's history, routines, notes and words: `~/Library/Application Support/Nib/pilot.json`
- Settings and recorded shortcuts: `defaults read com.fcascino.nib`
