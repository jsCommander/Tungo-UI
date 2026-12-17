# Godot Rules

- Reuse the game kit and wire scenes through typed components and signals.
- Keep runtime state separate from authored Resources and validate at the owning boundary.
- Render confirmed backend state and localize error guidance in Godot.
- Log important events and follow the standard GDScript section order.
- Keep UI sources, artwork and generated inputs in their owning paths.
- Verify visible changes with isolated user scenarios, graphical checks and clean engine logs.

Paths are relative to `godot/` unless they explicitly name the repository root.

## 1. Reuse infrastructure from `game_kit/`

Use the existing signal bus, dialogs, audio and data registries. Keep dependencies from the application to the kit so the kit stays application-agnostic. Avoid parallel managers and copied game logic from other projects.

## 2. Wire scenes through typed APIs and signals

Children emit signals; parents connect and react. Give repeated controls a typed `configure()` or update method instead of making parents fetch internal labels or images. Keep siblings independent. Route cross-system messages through `SB` so scenes do not depend on one another's internals.

## 3. Let `DialogManager` own modal behavior

Use `BaseDialog` and the kit's dialog hooks. Keep focus, duplicate-open protection and cleanup in `DialogManager`. Opening a modal must not pause VPN processing or backend events.

## 4. Find independent scene entities through groups

Use autoloads for cross-cutting services and persistent values. Keep scene-local behavior and references to windows, panels and dialogs with their scene owners.

## 5. Cache explicitly typed scene references

Mark referenced nodes `unique_name_in_owner = true`, use `%Name` only in the owning scene and cache the result in a typed `@onready` field. Reuse that field rather than repeating `%Name`, `$Deep/Path`, `get_node()` or `find_child()` lookups. Guard early `@tool` callbacks with `is_instance_valid()`.

## 6. Type GDScript declarations and collections explicitly

Declare types for variables, constants, arguments, return values and collections. Use typed UI models and reserve `Dictionary` or `Variant` for heterogeneous boundary data.

## 7. Pass inputs to calculation and formatting helpers

Keep helpers stateless and independent of autoloads so they can be used and verified in isolation. Put shared enums and constants in `Constants`.

## 8. Separate authored Resources from runtime state

Group authored schemas and instances by domain in `game_data/`. Duplicate shared external Resources before changing them. Keep runtime state in separate objects and leave imported profiles in the backend rather than `.tres` or `DR`.

## 9. Validate contracts at their owning boundary

Let the backend validate its inputs and display the outcome in the UI. Repeating backend validation in panels or dialogs, or adding speculative checks and fallback factories, makes the boundaries disagree.

## 10. Handle rejected actions and invalid external data as recoverable

Handle invalid imports, corrupt settings and filesystem failures explicitly. Use assertions for broken internal contracts or invalid authored content, with an actionable ID or path. Keep initialization and mutations outside assertions so they run in every build.

## 11. Render VPN state from confirmed backend snapshots

Send requests and display confirmed results; a button press does not establish a VPN connection. Keep the VPN protocol, encryption, packet processing and native profile storage in the Go/native backend.

## 12. Show the stable error identifier and localize the guidance

Look up the stable name and localizable explanation from the backend's numeric `code`. Display the number and name together, for example `501_connection_timeout`; put the localized next step in the notification.

## 13. Log important Godot events through `Log`

Use `Log.log_info`, `log_debug`, `log_warn` or `log_error` according to severity. Log state changes rather than frames so diagnostics stay searchable. Follow the repository-wide rule on English logs.

## 14. Use the prescribed GDScript section order

Use the exact headers in the reference below and omit empty sections. Put engine callbacks in Lifecycle, `_on_*` signal handlers in Handlers, public methods in Public and other methods in Private. Keep resource property setters with their declarations.

## 15. Name UI files with the `ui_` prefix

Use the ownership paths in the reference below. Move a script's `.uid` sidecar with it to preserve Godot resource references.

## 16. Keep UI mascot layers in `assets/ui/mascot/`

Keep bodies, expressions, eyes and masks there even when export scripts render external icons from them. Generate missing artwork with `scripts/art/openai_image.py` and approved style references instead of hand-authoring or rasterizing SVG substitutes. Generate icon inputs into ignored `assets/generated/` with `packaging/prepare_godot_assets.py`.

## 17. Use `-- --test-profile` for every automated Godot launch

Keep real `user://` profiles, original source-game progress and running sessions untouched. Test entry points must refuse to run without the test-profile argument.

## 18. Verify UI changes with affected scenarios and graphical checks

Run the affected scenes first, then headless import and `python3 scripts/godot_diagnostics_test.py` from `godot/`. Inspect full engine logs as well as exit codes. Normal runs must have no warnings, errors or shutdown leaks; fix causes rather than muting diagnostics or adding allowlists. Keep review screenshots and logs in ignored `godot/temp/ui-review/` with a `.gdignore` marker.

## Reference: GDScript section headers

```gdscript
# --- Enums ---
# --- Constants ---
# --- Signals ---
# --- Exports ---
# --- @onready ---
# --- State ---
# --- Lifecycle ---
# --- Handlers ---
# --- Public ---
# --- Private ---
```

## Reference: Godot paths

| Path | Purpose |
| --- | --- |
| `app/` | Main scene assembly |
| `components/ui/` | Application UI |
| `game_kit/components/ui/` | Reusable kit UI |
| `components/vpn/models/` | Typed runtime models |
| `components/vpn/` | Platform adapters |
| `utils/` | API transport and VPN display formatting |
| `resources/` | Themes and styles |
| `assets/` | Artwork and audio |
