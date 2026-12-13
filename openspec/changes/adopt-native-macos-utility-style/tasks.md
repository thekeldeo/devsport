# Tasks

## 1. System appearance

- [x] 1.1 Remove scene tint overrides in DevBarApp and verify native controls reflect a non-default macOS accent after a Swift build.
- [x] 1.2 Add shared labeled status presentation using semantic colors and symbols. Verify each supported state is distinguishable in grayscale and has a VoiceOver description.

## 2. Runtime navigation and logs

- [x] 2.1 Migrate ProcessConsoleWindowView sidebar to native selection, search and segmented categories. Verify saved project ordering, folder selection and disclosure, single-process rows and search during refresh.
- [x] 2.2 Replace MenuBarPopoverView cards and chips with flat sections and native controls. Verify all three categories, history flag behavior and opening a Docker result in the console.
- [x] 2.3 Migrate console detail actions, filters and banners to native controls. Verify existing shortcuts, enabled states and action access at minimum width.
- [x] 2.4 Style console output and LogDrawerView with opaque system backgrounds and monospaced text. Check multiline alignment, severity cues and existing pause, resume, copy and clear behavior under streaming load.

## 3. Editing and cleanup

- [x] 3.1 Replace SettingsView custom tabs and cards with native tabs and grouped forms. Verify all four sections remain accessible and edited preferences survive reopening.
- [x] 3.2 Migrate SavedProjectEditorView fields and actions. Verify invalid input, cancellation and saving a valid edit.
- [x] 3.3 Remove obsolete Material theme and component code, retaining needed layout helpers. Verify no M3 references remain in DevBarApp and run `swift build` with the macOS 14 target unchanged.

## 4. Integration checks

- [x] 4.1 Run `./scripts/run-tests.sh` and confirm console model, runtime console and history tests pass.
- [ ] 4.2 Inspect all five surfaces in light and dark appearances with Increase Contrast, keyboard navigation and VoiceOver. Record focus, icon labels, inactive selection readability and clipping results at narrow widths.
