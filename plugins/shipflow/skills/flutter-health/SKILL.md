---
name: flutter-health
description: Check a Flutter app for slow screens, dropped frames, slow startup, memory leaks and security problems with ShipFlow, then fix them and prove the fix. Use when the user says a Flutter app is slow, janky, leaking or using too much memory, or asks for a performance or security review of one.
---

# Flutter health check

Work in the folder that has the app's `pubspec.yaml`.

1. **Read the code first.** Call `scan_code` and `check_security`. Both take
   seconds and need no device. Treat the results as leads: open each line and
   confirm it before you change anything.
2. **Measure.** Ask which device to use if `flutter devices` lists several.
   - With a `benchmark/main.dart`: call `profile_app`. It also finds leaks.
   - Without one: tell the user you need them to use the app, then call
     `record_app`. `shipflow init` creates the benchmark; offer it.
   - For cheap phones, set `low_end` to true.
3. **Fix the most severe finding first**, one at a time. Follow the line and the
   suggestion in the report, and keep the behaviour of the app.
4. **Prove it.** Call `profile_app` again; the report lists what is fixed and
   what is new. For speed, call `compare_branches`, which measures the
   uncommitted changes against a base. It takes ten minutes or more, so say so.

Report numbers with the device they come from. Emulators only show relative
speed. Say when something was read from code but not measured.

Never print a secret that `check_security` points to. Tell the user to revoke it.

If the `shipflow` server does not start, the command is not installed. Ask before
running:

```sh
dart pub global activate --source git https://github.com/shivdvaioo/shipflow --git-path packages/shipflow_cli
```
