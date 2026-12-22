---
name: flutter-optimize
description: Make a Flutter app faster in a measured loop with ShipFlow - baseline, one change, measure again, keep it or undo it. Use when the user wants a slow screen, scrolling, animation or startup of a Flutter app fixed, or asks whether a change made it faster.
---

# Make a Flutter app faster

A change counts only if a measurement shows it. Never report an improvement you
did not measure.

## Before you start

- Agree on the target: which screen, and what is slow about it.
- Run `git status`. If there are uncommitted changes, ask before you touch those
  files, so that your work can be undone without losing theirs.
- Without `benchmark/main.dart`, or if the screen is not in it, offer
  `/shipflow:flutter-setup`. `record_app` works too, but two recordings of a
  person using the app are not a fair comparison.

## The loop

1. **Baseline.** Call `profile_app` and note the numbers of the target screen.
2. **Choose one finding.** Take the one that costs the most on that screen. Read
   the code around the line and say why it is slow before you change it.
3. **Change one thing.** Keep it small. Keep what the user sees and what the code
   returns the same.
4. **Check that it still works.** Run `dart analyze`, and the tests of the app if
   the project allows it. Follow the project's own rules about where tests run.
5. **Measure again.** Call `profile_app` on the same device. The report lists what
   is fixed and what is new.
6. **Keep or undo.** Better: keep it. No clear difference, or something else got
   worse: undo your own edits, and say that the idea did not work.
7. Repeat until the target is met, or until two ideas in a row do not help. Then
   stop and tell the user what you would try next.

## Prove it

Small differences between two profiles are noise. For a number to put in a pull
request, call `compare_branches` with the base branch. It measures startup and
the time to open each screen on Android, both versions in turns. It takes ten
minutes or more, so say so first. A result it marks as noisy proves
nothing either way.

## Do not

- Raise a threshold, add `// shipflow:ignore` or change the benchmark to make a
  result look better.
- Remove a feature, an animation or a check to gain speed without asking.
- Compare numbers from different devices, or call emulator numbers the speed of a
  phone.
- Commit or push unless the user asks.

## Finish with

| Change | Before | After | Kept |
|---|---|---|---|

and the device, the build mode, and what is still slow.
