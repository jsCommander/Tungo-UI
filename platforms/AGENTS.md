# Platform Integration Rules

- Bind OS dependencies at the application's startup entry points.
- Keep runtime integration in OS-specific directories and the VPN library behind its public API.
- Keep Android sources together and stage launcher inputs from shared originals.
- Keep the privilege boundary explicit.
- Open and clean up TUN resources through the adapter lifecycle.

## 1. Bind OS dependencies at the actual startup entry point

Use `vpn-backend/main_<OS>.go` on desktop and `platforms/android/service.go` on Android. Keep runtime integration in `platforms/linux/`, `platforms/macos/`, `platforms/windows/` or `platforms/android/`. Keep shared backend orchestration in one place. Avoid a generic desktop facade and packages, files or helpers whose only job is forwarding one call.

## 2. Import the public VPN API and leave reusable TUN implementations there

Use `tungo/vpn` rather than core `internal` packages. Keep reusable desktop TUN implementations in the TunGo library so application integration stays platform-specific.

## 3. Keep Android sources together under `platforms/android/`

Keep Go, JNI, Kotlin and Gradle together. Configure source sets for `kotlin/`, `resources/`, `tests/kotlin/` and `AndroidManifest.xml` at the Android module root rather than adding nested `src/main` or `src/test` directories.

## 4. Stage Android launcher inputs at build time

Use the shared 192px originals in `branding/` and stage them in Android's `build/generated/frog-images/` before merging resources. Do not check in generated inputs or create Android resource directories in `branding/`.

## 5. Keep the elevated process on the connection protocol

Use the backend's application-specific privilege-boundary protocol. The elevated desktop entry point is `vpn-backend/tunnel-process/`; only the unprivileged backend may open the database.

## 6. Open TUN interfaces only in the adapter's `Open`

The factory returns an unopened adapter. `Close` releases owned resources even after a failed `Open`.
