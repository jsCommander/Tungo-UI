# Repository Rules

- Preserve user work and keep private data out of artifacts.
- Write diagnostic and journal messages in English.
- Keep shared branding and tooling in their owning directories.
- Keep Go and Python tests beside the code they cover.
- Document lasting contracts and report verification in chat.

## 1. Preserve existing user work

Keep unfamiliar edits, original artwork, audio, fonts and styles. Ask before deleting assets.

## 2. Keep private data out of artifacts

Keep private keys and full user configurations out of Resources, settings, logs, signal traces, screenshots and version control. Exclude sensitive payloads from diagnostics.

## 3. Write diagnostic and journal messages in English

Keep log text independent of the interface language so the same event can be searched and compared across installations.

## 4. Reuse complete branding originals across consumers

Use root `branding/` for shared frogs used by app icons, catalogs, installers and native notifications. Name originals by expression, background or transparency, and resolution. Keep fonts, audio, generic UI assets, installer styles and platform launcher layouts, backgrounds and XML with their consumers.

## 5. Keep tooling and output with their owners

Use the paths in the reference below so runtime code stays separate from build and publishing tooling. Keep one-off tools and output in ignored `temp/` with a `.gdignore` marker. Keep the F-Droid publisher, its adjacent test, settings and metadata together in `publishing/fdroid/`.

## 6. Keep Go and Python tests beside production code

Name tests `*_test.go` or `*_test.py`. Adjacent tests make ownership clear and replace separate test or unit directories for these languages.

## 7. Document lasting contracts in `docs/`

Keep `docs/ARCHITECTURE.ru.md` and `docs/BUSINESS_ENTITIES.ru.md`. Keep the root `README.md` short and link to the docs. Put directory-specific agent rules in that directory's `AGENTS.md` without copying inherited rules. Add separate guides, migration notes or catalogs only when requested. Keep task context, change history, progress, machine-specific paths and test evidence out of specs. Report what was verified, what was not, and any pre-existing failures in the task response.

## 8. Write release notes with each user-visible change

Update `publishing/github_releases/notes/unreleased.md` in the same change. Use `## Что нового` and `## What's new` with matching Russian and English lists. Write one short `- ` line per improvement in plain text. Say what users can now do or which problem went away, including the platform when relevant. Skip implementation details, commit titles, internal chores and vague claims. Merge related points.

At version bump, rename the draft to `notes/vX.Y.Z.md` beside the publisher before tagging. Start a fresh draft for the next change. GitHub and the Updates page share this text.

## Reference: Repository paths

Paths here are relative to the application repository root.

| Path | Purpose |
| --- | --- |
| `go.mod` | Application Go module at the repository root |
| [`godot/`](godot/AGENTS.md) | Godot project; `res://` resolves here |
| [`godot/tests/`](godot/tests/AGENTS.md) | Godot user scenarios and fixtures |
| [`vpn-backend/`](vpn-backend/AGENTS.md) | VPN backend and desktop tunnel entry point |
| [`platforms/`](platforms/AGENTS.md) | OS runtime integration |
| `packaging/` | Build and installer tooling |
| `publishing/` | Publication tooling and catalog metadata |
| `scripts/` | Reusable tools |
| `temp/` | Ignored one-off tools and output |
| `releases/` | Builds |
