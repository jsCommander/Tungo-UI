# Project Rules

## Scope and Ownership

- Paths below are relative to the application root (`ui/` in the combined
  checkout, or the root of the future UI repository). Its Go module imports
  only `tungo/vpn`, never the VPN core's `internal` packages.
- Keep the Godot project in `godot/`; `res://` resolves inside it. Godot-specific
  paths below are relative to that directory. The Go module lives at this root.
- Keep application data structures in `vpn-backend/models/`, SQLite/GORM and schema
  migrations in `vpn-backend/database/`, business logic in `vpn-backend/services/`
  (grouped by profiles, journal, routing, settings and vpnconnection), and
  HTTP routes, controllers, authorization and service coordination in `vpn-backend/httpapi/`.
  Keep the shared runtime file and backend instance lock in `vpn-backend/utils/`.
  Keep the WebSocket handler in `httpapi/` focused on JSON event delivery,
  without direct calls to the database or services. HTTP controllers compose services and public views
  without depending on platform implementations.
  Models contain data contracts, not defaults, validation or routing decisions.
  Services depend on models/database, never HTTP API or WebSocket.
  Database does not depend on services or the API. Do not add catch-all
  app/types packages, SQL outside database, or duplicate models.
  Use GORM for database operations and Gormigrate for versioned schema changes
  in `vpn-backend/database/`. Keep migration IDs immutable, enable transactions
  and reject unknown migration IDs; commit schema and migration status together.
  Do not auto-sync production tables from current models or log SQL with private data.
  Only the unprivileged Go backend opens the database; Godot and the elevated
  tunnel process never do. JSON data migrations preserve IDs and original files and
  commit completion markers atomically with the imported data.
  JSON files are migration inputs only, never a runtime storage backend or
  fallback. Run data migrations explicitly before constructing the services.
- Keep the elevated desktop entry point in `vpn-backend/tunnel-process/`.
  The connection manager, local HTTP server and database run without elevation.
- Keep runtime integration in explicit OS directories: `platforms/linux/`,
  `platforms/macos/`, `platforms/windows/` and `platforms/android/`. Do not group
  different operating systems under a synthetic desktop platform or root facade.
  Bind OS dependencies in the actual `main_<OS>.go` startup code, not forwarding
  helpers. Keep shared backend orchestration in one place.
- Do not add pass-through packages or files that only forward one call.
  Keep the shared privilege-boundary protocol with the backend connection
  contract; it is application-specific, not part of the public VPN library.
- Keep build and installer tooling in `packaging/`, publication tooling and
  catalog metadata in `publishing/`. Neither belongs to runtime platform code.
  Keep the F-Droid publisher, its adjacent test, settings and metadata together
  in `publishing/fdroid/`, not split across the publishing root or a tests folder.
- Android Go, JNI, Kotlin and Gradle belong together in `platforms/android/`.
  Use `kotlin/`, `resources/`, `tests/kotlin/` and the root `AndroidManifest.xml`;
  configure Gradle source sets instead of adding nested `src/main` or `src/test`.
  Reusable desktop TUN implementations belong to the TunGo library, not here.
- Keep shared branding at the application root in `branding/`, alongside `godot/`,
  never inside the Godot project. Keep complete, reusable frog images there,
  named by expression, background/transparency and resolution, not by platform
  or consumer. Reuse these sources across app icons, catalogs, installer artwork
  and native notifications instead of maintaining consumer-specific source copies.
  Keep platform-specific launcher layouts, backgrounds and XML with their platform.
  UI-only bodies, expressions, eyes and masks belong in `godot/assets/ui/mascot/`,
  even when a Godot export script uses them to render external icon variants.
  Do not put fonts, audio, generic UI assets or installer styling in branding.
  Godot's icon inputs are prepared into ignored `godot/assets/generated/` by
  `packaging/prepare_godot_assets.py`. Android stages the shared 192px images into
  `build/generated/frog-images/` before merging resources. Generated inputs are
  not additional sources; do not keep Android resource directories in branding.
- A TUN factory prepares an unopened adapter. `Open` creates/opens the interface;
  `Close` cleans up owned resources, including after a failed `Open`.
- Keep VPN protocol, encryption, packet processing and native profile storage
  in the Go/native backend, not GDScript or UI scenes.
- Treat backend snapshots as authoritative. UI sends requests and displays
  confirmed results; a button press must not invent a connected state.
- Do not store private keys or full user configurations in Resources, settings,
  logs, signal traces, screenshots or version control.

## Reuse and Composition

- Check `game_kit/` before building infrastructure. Application code depends on
  the kit, never the reverse. Keep the kit application-agnostic.
- Reuse the signal bus, dialog, audio and data-registry infrastructure when
  needed. Do not build parallel managers or autoload scene-local behavior.
- Assemble scenes from small child components. Preserve `BaseDialog` and kit
  extension contracts instead of duplicating orchestration.
- Children emit signals; parents connect and react. Siblings do not reach into
  each other's internals. Cross-system requests and events go through `SB`.
- Keep modal focus, duplicate-open protection and cleanup in `DialogManager`.
  Opening a dialog must not pause VPN processing or backend event delivery.
- Find independent entities through groups. Autoloads hold cross-cutting
  services and persistent values, not references to windows, panels or dialogs.

## Typed Scene Boundaries

- Mark referenced nodes `unique_name_in_owner = true` and cache them in explicitly
  typed `@onready` fields. Use `%Name` only inside the scene that owns it.
- Use cached references in methods, not repeated `%Name`, `$Deep/Path`,
  `get_node()` or `find_child()` lookups.
- Give repeated UI elements a typed `configure()`/update API. Parents must not
  fetch their internal labels or images with string paths.
- Guard editor-time cached references with `is_instance_valid()` when `@tool`
  callbacks may run before `@onready`.
- Tests may inspect fixture internals to assert layout and visibility; this
  exception is for assertions, not runtime code.
- Explicitly type variables, constants, arguments, return values and collections.
  Use typed models in UI; `Dictionary`/`Variant` are for heterogeneous boundary data.
- Put shared enums and constants in `Constants`. Keep calculations and formatting
  in stateless helpers that receive inputs rather than read autoloads.

## Data and Validation

- Keep authored Resource schemas and instances together in `game_data/`, grouped
  by domain. Shared external Resources are immutable; duplicate before mutation.
- Keep runtime state in separate objects. Imported profiles are backend data,
  not authored `.tres` content and not entries in `DR`.
- Check each contract at its owning boundary. Do not repeat backend validation
  in every panel or dialog, or add speculative checks and fallback factories.
- Assert broken internal contracts and invalid authored content with an
  actionable ID/path. Keep required initialization and mutations outside asserts.
- Handle rejected actions, invalid imports, corrupt settings and filesystem
  failures explicitly as recoverable boundary conditions, not assertions.
- Use `Log.log_info`, `log_debug`, `log_warn` and `log_error` for important events;
  do not add per-frame logging or log sensitive payloads.

## GDScript Section Order

Omit empty sections and use these exact headers in order:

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

- Keep engine callbacks in Lifecycle, `_on_*` signal handlers in Handlers,
  public methods without a leading underscore in Public and other methods in Private.
- Keep resource property setters with their declarations.

## Files and Assets

- Keep application UI under `components/ui/` and reusable kit UI under
  `game_kit/components/ui/`. Prefix scene/script filenames with `ui_` and preserve
  script `.uid` sidecars when moving files.
- Keep `app/` for main scene assembly, `components/vpn/models/` for typed
  runtime representations, `components/vpn/` for platform adapters,
  `utils/` for the API transport and VPN display formatting, `resources/` for
  themes/styles and `assets/` for artwork/audio.
- Preserve existing images, audio, fonts, styles and original application artwork,
  including assets under `unused/`. Do not delete them without explicit approval.
- Generate missing artwork with `scripts/art/openai_image.py` and approved style
  references. Do not hand-author SVG substitutes or rasterize them as generation.
- Do not overwrite unfamiliar user changes or copy another project's game logic.
- Keep reusable tools in `scripts/`. Put one-off tools, output and evidence under
  ignored `temp/` with a `.gdignore` marker; reserve `releases/` for builds.

## Documentation

- Keep all application documentation in `docs/` at the application root, beside
  `godot/`, never under the Godot project or individual components.
  Keep `ARCHITECTURE.ru.md` and `BUSINESS_ENTITIES.ru.md`.
  Do not add separate development guides, migration notes or resource catalogs
  unless explicitly requested. Keep each rule in one section.
- Write canonical architecture, terminology and data contracts, not work diaries,
  change histories, progress entries, test results or verification evidence.
- Do not include task context, machine-specific paths or local environment state.
- Keep root Markdown to a short `README.md` with documentation links and actionable
  rules in `AGENTS.md`; do not add nested READMEs or duplicate instruction files.
- Report work and verification in the task response, not in specifications.

## Verification and Profile Safety

- Keep Python and Go tests beside the code they check, named `*_test.py` and
  `*_test.go`. Do not add separate test/unit directories for these languages.
- Every automated Godot launch uses `-- --test-profile`. Do not read or modify
  real `user://` profiles or the original source game's progress during verification.
- Persistence tests select a new isolated fixture path before enabling writes,
  restore the disabled-write boundary and delete only their own fixture files.
- Run affected scenarios, headless import, `python3 scripts/godot_diagnostics_test.py`
  and graphical checks for UI changes. Inspect logs, not only exit codes.
- Normal runs must have zero warnings, errors or shutdown leaks. Fix causes;
  do not mute diagnostics, add blanket allowlists or weaken failing checks.
- Keep expected failure-path fixtures in separate processes. Keep logs and
  screenshots under ignored `temp/ui-review/` and do not disturb existing sessions.
- Report exactly what was and was not verified, including any pre-existing failures.
