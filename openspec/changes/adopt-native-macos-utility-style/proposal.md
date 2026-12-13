# Proposal

## Why

DevBar uses native windows but draws its own Material 3 controls and cards. System controls and compact rows will make selection, focus and actions familiar across the console and menu bar while leaving more room for runtime data.

## What Changes

- Replace Material styling across the console, popover, log drawer, Settings and saved project editor with macOS controls and system typography.
- Use native sidebar selection, flat runtime sections and monospaced output on an opaque background.
- Follow system appearance and accent preferences. Pair status colors with text or symbols.
- Preserve current navigation, shortcuts, feature flags and runtime actions.

## Capabilities

### New Capabilities

- `native-macos-presentation` defines how DevBar presents controls, runtime information and logs across macOS surfaces.

### Modified Capabilities

None. Existing category, history and responsiveness requirements remain in force.

## Impact

Changes are confined to DevBarApp scene styling, views and theme helpers. Keep macOS 14 support, DevBarCore behavior, persisted settings and dependencies unchanged.
