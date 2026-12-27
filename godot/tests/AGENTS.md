# Godot Test Rules

- Use the real application for observable user scenarios and keep utility tests outside Godot launches.
- Make scene tests independent, typed and runnable by full name.
- Isolate persistence and backend state from real profiles and connections.
- Require bounded waits, meaningful assertions and a clear failing exit status.
- Run intentional failure cases in separate processes and preserve checks for retained behavior.

## 1. Exercise user scenarios through real input

Use clicks, taps, keys and gestures the user can perform. Assert the visible result. Private handler calls and fabricated completion events bypass the behavior being tested.

## 2. Test utility contracts outside application launches

Use plain Python or Go tests for utility inputs, outputs and errors. Avoid assertions about helper algorithms, internal representation or incidental scene ancestry.

## 3. Make each scene scenario runnable on its own

Use directly runnable `.tscn` scenes and recreate fixture state between cases. Put arrange, action and assertions inside each `it`, one user behavior per case. Use the scene-based `TestSuite` in `game_kit/components/testing/` for `describe` and `it`, checks, reporting, filtering and real-time deadlines. Keep setup, input and cleanup in `tests/support/` instead of adding a suite registry or discovery framework.

## 4. Keep test listing side-effect free

`--list-tests` must not create the application or start a backend. Make `--test=<full name>` run without first executing another test.

## 5. Assert observable outcomes using typed fixture references

Before adding a test, name the user action and the observable failure it prevents. Check results such as opening the intended page, copying selected text, dismissing an error without reconnecting, or exporting the requested records. Use typed references and models to locate controls and read results. Cover shared behavior once per outcome or meaningful boundary.

Do not assert node classes, scene ancestry or private runtime state. Use screenshots for visual review. Do not lock tests to exact positions, dimensions, spacing, colors, theme resources or animation progress. Use different window sizes when they exercise a different interaction or a real usability risk. Prove reachability by performing the action and checking its result. Do not add a test solely to capture a screenshot.

## 6. Enable writes only for a fresh persistence fixture

Select the test-only storage path before enabling writes. Disable writes after the test and before switching paths. Delete only files that test created. Leave release builds and real VPN connections untouched.

## 7. Prove native end-to-end actions with an isolated real backend

Response fixtures may prepare display states through the public view boundary. For the import or connection action being proved, use a real backend in isolated test mode instead of fabricating the completion.

## 8. Bound waits and fail when a scenario has no checks

Require a clear PASS/FAIL result, at least one assertion and a nonzero exit code on failure. Give every wait a deadline so failed scenarios cannot hang verification.

## 9. Run intentional failures in a separate process

Assert the exact expected failure in its own process. Preserve internal assertions and engine diagnostics so unexpected failures remain visible.

## 10. Update tests to match intentional behavior changes

Remove obsolete expectations when the feature changes. Keep assertions for retained behavior and do not recreate removed application APIs to make obsolete tests compile.
