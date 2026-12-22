---
name: flutter-health
description: Give an overview of the health of a Flutter app with ShipFlow - slow screens, dropped frames, startup, memory leaks and security - and say what to fix first. Use when the user asks what is wrong with a Flutter app or wants a general check. For one known problem use flutter-optimize or flutter-leaks.
---

# Flutter health check

Work in the folder that has the app's `pubspec.yaml`. This skill only looks.
It changes no code.

1. **Read the code.** Call `scan_code` and `check_security`. Both take seconds
   and need no device. Open the lines they name: the results are leads, and some
   are wrong. Leave out the ones that are.
2. **Measure,** if a device is connected. Ask which one if `flutter devices`
   lists several.
   - With a `benchmark/main.dart`: call `profile_app`. It also finds leaks.
   - Without one: ask the user to use the app, then call `record_app`. Offer
     `/shipflow:flutter-setup`, which makes later checks repeatable.
   - For cheap phones, set `low_end` to true.
3. **Report** at most five problems, worst first: the line, what it costs, how
   you know (measured, or only read from the code) and the fix. Say which checks
   you could not run.
4. **Offer the next step:** `/shipflow:flutter-optimize` for speed,
   `/shipflow:flutter-leaks` for memory, `/shipflow:flutter-security` for a full
   security review.

Report numbers with the device they come from. Emulators only show relative
speed. Never print a secret that `check_security` points to. Tell the user to
revoke it.

If the `shipflow` server does not start, the command is not installed. Ask before
running:

```sh
dart pub global activate --source git https://github.com/shivdvaioo/shipflow --git-path packages/shipflow_cli
```
