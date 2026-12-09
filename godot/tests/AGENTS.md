# Test Rules

- Launch the real Godot application only for user scenarios: actions available
  through the UI and their observable consequences. Use real clicks, taps, keys
  and gestures; never call private handlers or fabricate completion events.
- Utility tests belong outside the application launch, in plain Python or Go
  tests. Check only external input/result/error contracts, never internal fields,
  representation, helper algorithms, scene ancestry or incidental implementation.
- Keep directly runnable `.tscn` scenarios small. Recreate fixture state between
  independent cases without building a suite registry or discovery framework.
- Use the scene-based `TestSuite` from `game_kit/components/testing/` for
  `describe` / `it`, checks, reporting, filtering and real-time deadlines.
  Keep application setup, input helpers and cleanup in `tests/support/`.
- One `it` is one independently runnable user behavior, with arrange/action/assert
  code inside its body. `--list-tests` must not create an app or start a backend;
  `--test=<full name>` must work without running another test first.
- Test shared behavior once per outcome or meaningful boundary, not once per
  profile name, catalog entry or artwork variant.
- Do not recreate removed application APIs to keep obsolete tests compiling.
- Use explicitly typed fixture references and models. Read UI nodes only to
  locate controls or assert visible text, appearance, reachability and layout;
  do not test node classes, tree structure or private runtime state.
- Every automated Godot launch includes `-- --test-profile`; executable fixtures
  refuse to run without it. Do not read or modify real user profiles or progress.
- Persistence fixtures select new isolated paths before enabling writes, restore
  the disabled-write boundary and clean up only their own files.
- Every scenario has bounded waits, a clear PASS/FAIL result, nonzero checks and
  a nonzero exit code on failure. Zero assertions is not a passing test.
- Check complete engine logs as well as exit codes. Normal launches must have
  no warnings, errors or shutdown leaks; do not hide them with allowlists.
- Keep intentional failure fixtures in separate processes and assert the exact
  expected failure. Never mute internal assertions to keep a fixture running.
- Run the affected scene first; broad diagnostics are final verification.
  Graphical checks are required for visible UI changes.
- Keep screenshots and logs under ignored `temp/ui-review/` with `.gdignore`.
  Do not change running editor sessions, release builds or real VPN connections.
- Backend response fixtures may prepare display states through the public view
  boundary. They must not be used to fake completion of the import or connection
  action being proved; native end-to-end stories use an isolated real backend.
- Change obsolete expectations only when the corresponding feature is intentionally
  removed, not to hide a regression in retained user behavior.
