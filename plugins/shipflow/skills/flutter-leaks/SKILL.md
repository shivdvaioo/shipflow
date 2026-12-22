---
name: flutter-leaks
description: Find memory leaks in a Flutter app with ShipFlow, fix them and prove that they are gone. Use when a Flutter app uses more and more memory, gets slower over time or is closed by the system, or when the user asks about leaks, dispose, listeners, streams or timers that keep running.
---

# Fix memory leaks in a Flutter app

1. **Look.** Call `scan_code`. It needs no device, but only reads the code: treat
   each `leak`, `not_disposed` and `growing` result as a question.
2. **Prove.** Call `profile_app`. It opens and closes every screen in
   `benchmark/main.dart` and counts what stays in memory. The report names what
   keeps the object alive. `record_app` does not find leaks. If the benchmark is
   missing, offer `/shipflow:flutter-setup`.
3. **Read before fixing.** Find out who owns the object:
   - Made in this class: release it in `dispose()`, before `super.dispose()`.
   - Passed in through the widget: remove your listener, but do not dispose the
     object. Its owner still uses it.
   - A listener written as a closure cannot be removed. Make it a method first.
   - A widget that can get a new object also needs `didUpdateWidget`.
   - A static list or map that grows needs a limit, or a place to clear it.
   - Shared for the whole life of the app: that is not a leak.
4. **Fix one leak at a time,** the worst first. Run `dart analyze`.
5. **Prove it again** with `profile_app`. The leak must be listed as fixed. If it
   is not, something else holds the object as well: follow the new path in the
   report instead of adding more clean-up at random.

Controllers that were never disposed show up at run time in debug builds only:
`shipflow profile --device <id> --debug`.

Do not add `// shipflow:ignore` to a leak that `profile_app` has proven. Say
clearly which leaks were proven and which were only read from the code. Commit
only if the user asks.
