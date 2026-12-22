# Architecture

```mermaid
flowchart LR
  subgraph PR[Pull request]
    direction TB
    T[Analyze, unit tests,<br>coverage] ~~~ I[Integration tests<br>on an emulator]
    BH[Build head APK] --> B
    BB[Build base APK] --> B
    B[shipflow bench<br>base and head take turns] --> P[shipflow profile<br>head only]
    P --> G{shipflow compare}
    G --> C[Comment and<br>HTML report]
  end
  PR -->|merge| M[main: append medians to<br>the perf-data branch]
  M -->|tag v1.2.3| R[Build, sign, checksum,<br>release notes]
  R --> GH[GitHub release]
  R -.->|with secrets| S[Play internal track<br>and TestFlight]
```

## Parts

| Path | What it is |
|---|---|
| `packages/shipflow_cli` | The `shipflow` command: bench, compare, profile, coverage, history, version, changelog |
| `packages/shipflow_bench` | Small in-app helper that opens each screen and reports timings |
| `.github/workflows/flutter-quality.yml` | Reusable workflow that other repositories call |
| `.github/workflows/flutter-release.yml` | Reusable workflow from tag to signed release |
| `.github/workflows/self-test.yml` | Weekly proof that the gate and the profiler still catch planted problems |
| `.github/workflows/compatibility.yml` | Monthly run on Wonderous, a production app |
| `app` | Small sample app for ShipFlow's own tests |

## How the gate decides

The usual approach stores a baseline in git and compares new results with it.
Two CI runs land on different machines, though, and that difference is easily
larger than the regression you are looking for.

ShipFlow measures both builds in one job, on one emulator, taking turns: base
head, head base, base head, head base. Slow drift of the machine then affects
both builds equally. Each turn reinstalls the app, compiles it ahead of time,
discards one warm-up launch and records five cold starts.

- **Startup** is Android's own "Fully drawn" time, which Flutter reports with
  its first frame.
- **Screens** are timed inside the app, from the navigation call until the
  first frame containing the new route has been rasterized.
- **App size** is the size of the APK.

A timing fails the build only if all three hold:

1. the median is more than 12% or 200 ms slower;
2. the difference is at least 10 ms, because 12% of a very fast screen is
   below what an emulator can resolve;
3. the 95% bootstrap interval of the change excludes zero.

If only the first two hold, the row is marked as noisy and passes.

Launches of one turn share the state of the machine: in our own runs their
correlation reached 0.57. The bootstrap therefore resamples whole turns first
and launches within them second.

`shipflow calibrate` measures how well this works from runs that compare a build
with itself. Three such runs from GitHub's machines give 144 comparisons:

| | Result |
|---|--:|
| False alarms | 0 of 144 |
| Startup 10% slower | caught 21% of the time; the limit is 12% |
| Startup 15% slower | caught 100% of the time |

The 144 come from relabelling the same three runs, so they are not independent.

**Slow drift** needs a separate check, because ten slowdowns of 2% each pass one
by one. Comparing with stored numbers does not work: the same code started in
anything from 1424 to 2049 ms, depending on the machine GitHub assigned. Instead,
a weekly run builds the commit from 30 days ago and measures it next to today's
on one machine.

## How the profiler works

`shipflow profile` starts a profile build, connects to its Dart VM service
and asks the in-app helper to visit every screen. On Android it can launch a
prebuilt APK with `adb`; every other device goes through `flutter run`. It makes three passes, because the measurements disturb each other:

1. **CPU and frames**, three visits. Reads the sampling profiler per screen and
   the engine's frame timings.
2. **Widget builds**, one visit with Flutter's build tracing on. Tracing makes
   builds slower, so no timing is taken from this pass. Offscreen layers,
   intrinsic layout passes and platform channel messages come from the same
   trace. The raw trace is saved
   for [ui.perfetto.dev](https://ui.perfetto.dev).
3. **Memory**, two heap snapshots after forced garbage collections with five
   visits in between. A class that gains an instance per visit is reported as a
   leak. For each leak the VM is asked what still references it. The callback
   found on that path is matched with the registrations in the source of the
   class, which gives the line and the missing clean-up. If memory does not name
   a callback, the line is a guess and is called "possible cause".

CPU samples, frame timings and trace events share one clock, which is how they
are assigned to screens. Each CPU sample is charged to the innermost function
from your own packages, so a slow `List.sort` shows up under the function that
called it.

`scan` and `security` match patterns in the text of the project instead of a
resolved syntax tree. That needs no `pub get` and takes seconds, but it cannot
follow a value from one file to another, so results are leads and not proofs.

The start is split with marks on the same clock: when the engine starts, when
`main()` starts, and the first frame's build and raster times. What Android
measured beyond that is the system and native code. iOS does not report that
part to us.

The **hitch ratio** is Apple's measure for smoothness, milliseconds of delay per
second. We derive it from frame durations: a frame that needs more than its
budget skips one or more refreshes.

`shipflow record` makes one pass over whatever you do in the app, without the
helper. Frames come from the events Flutter posts in every profile build. It
cannot tell screens apart and does not look for leaks, because nothing is
visited repeatedly.

The rules behind "What to fix" are plain thresholds in
[`findings.dart`](../packages/shipflow_cli/lib/src/profile/findings.dart).

## Decisions

- **Plain `adb` instead of `flutter drive`.** Drive rebuilds and attaches a
  debugger. Prebuilt APKs make it possible to alternate builds and to launch
  them the way a user does.
- **History is a record, not a gate.** Medians from main go to the `perf-data`
  branch with a trend chart. They come from different machines, so they show
  long-term direction only.
- **Actions are pinned to commits**, and release builds do not restore caches
  that other workflows can write to.
- **iOS checks on pull requests are opt-in**, because macOS runners cost ten
  times as much. Store builds for iOS run on tags.

## Limits

- Emulators rasterize in software. Raster jank is therefore reported only on
  real devices, and absolute times are not what users see.
- There is no battery or thermal profiling.
- The gate runs on Android emulators only. iOS simulators run debug builds, so
  they show leaks, rebuilds and requests but no timings.
- Speed profiling on a physical iPhone has not been tested yet.
- Network calls are captured from `dart:io`, not from native plugins.
