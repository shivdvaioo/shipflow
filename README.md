# ShipFlow

Finds out why a Flutter app is slow, stops pull requests from making it slower,
and turns a git tag into signed store builds.

- **Profile** any Flutter app and get one report with a ranked list of what to
  fix. Works without changing the app.
- **Gate** every pull request on startup time, screen times and app size.
- **Check** the code for likely leaks and security problems in seconds, without a
  device.
- **Release** by pushing a tag: versioned, signed, uploaded, with release notes.

## Try it on your app

```sh
dart pub global activate --source git https://github.com/shivdvaioo/shipflow \
  --git-path packages/shipflow_cli

cd my_app
shipflow scan                   # likely leaks and slow lists, no device needed
shipflow security               # reviews code and settings, offers fixes
shipflow record --device <id>   # from `flutter devices`
```

Use the app, press Enter, open `profile/report.html`. When you want this on
every pull request, run `shipflow init`. To compare two branches yourself, run
`shipflow compare-branches main my-branch`. To let an AI coding tool find a
problem and prove its fix, run `shipflow mcp`, or install the
[Claude Code plugin](plugins/shipflow/README.md). The [adoption guide](docs/ADOPTING.md)
covers flavors, secrets, code generation and monorepos.

![Profile report](docs/images/report.png)

## What it finds

| Area | Measured |
|---|---|
| Frames | Build and raster times with percentiles, dropped frames, hitch ratio, 60 to 120 Hz |
| CPU | Flame graph and hottest functions, charged to the function of yours that caused them |
| Widgets | Rebuilds per widget and frame, intrinsic layout passes, offscreen layers |
| Security | Secrets in the code, unencrypted storage and traffic, signing, Android and iOS settings, vulnerable packages |
| Memory | Leaks, growing lists, allocations, garbage collection, images decoded larger than shown |
| Startup | Time to first frame, split into system, Flutter engine, your `main()` and first screen, and on to a usable home |
| Screens | Time to first frame, and to real content |
| Slow phones | Estimate of what would stutter on a phone several times slower |
| Traffic | HTTP requests, platform channel messages |
| Size | App size by Dart code, engine, assets and native code |

Every finding names the evidence and a fix. This is what it says about a screen
in the sample app that was [built badly on purpose](app/lib/src/flaws.dart):

> 🔴 **cheapestOf is expensive on flawed** · 173.0 ms per visit, 53% of the CPU
> time (package:shipflow_demo/src/flaws.dart).
> _Cache the result or compute it once outside build(). Move pure computation
> above a few milliseconds to Isolate.run()._
>
> 🔴 **_FlawedScreenState is leaking** · 5 more live instances after 5 visits and a
> garbage collection. Kept alive by ShopApp.cart → Cart._listeners →
> _FlawedScreenState._onCartChanged(). It also keeps FlawedScreen.
> `lib/src/flaws.dart:28` `widget.cart.addListener(_onCartChanged);`
> _Add `widget.cart.removeListener(_onCartChanged);` to dispose()._
>
> 🟠 **FlawedPrice rebuilds in most frames on flawed** · 1192 builds, in 149 of
> 154 frames.

## Does the gate work?

The [self-test](.github/workflows/self-test.yml) checks that every week. It
compares a build with itself, then with a copy that starts 300 ms slower. Startup
time in the run of 22 December 2026, medians of 20 cold starts per build:

| Comparison | Base | Head | Change | 95% interval | Result |
|---|--:|--:|--:|:-:|---|
| Same build twice | 1514 ms | 1533 ms | +1.3% | −4.0% … +7.7% | ✅ passes |
| 300 ms slower | 1424 ms | 1650 ms | +15.8% | +5.2% … +22.2% | ❌ blocked |

Most setups compare a pull request with numbers stored earlier on a different
machine. ShipFlow runs both builds on the same emulator, taking turns, and fails
only if the difference is large and statistically clear.
[How it decides](docs/ARCHITECTURE.md#how-the-gate-decides).

It is also tested on [Wonderous](https://github.com/gskinnerTeam/flutter-wonderous-app),
a published app with a native splash screen, go_router and about 30 packages:

- `shipflow record` profiled the unmodified app while a script swiped through it.
- The benchmark starts the app's own `main()` and opens three screens
  [by link](compat/wonderous/main.dart). Nothing in the app was changed.
- The profile listed 19 things to look at, among them a timeline that misses the
  frame budget in 9 of 53 frames, with about 50 markers rebuilt in every frame.

## What runs where

| | Android phone\* | Android emulator | iPhone, iPad\* | iOS simulator |
|---|:-:|:-:|:-:|:-:|
| Startup, frames, CPU | ✅ | ✅ relative only | ✅ | – |
| Leaks, rebuilds, requests | ✅ | ✅ | ✅ | ✅ |
| Pull request gate | – | ✅ | – | – |

\* Not yet tried on physical devices: all results so far come from emulators and
simulators. The store upload has not been tried with real store accounts either.

iOS simulators cannot run optimized Flutter builds, so ShipFlow leaves speed
out there instead of printing misleading numbers. Battery use is not measured.

## In this repository

- [`packages/shipflow_cli`](packages/shipflow_cli): the `shipflow` command
- [`packages/shipflow_bench`](packages/shipflow_bench): opens and times screens inside the app
- [`.github/workflows`](.github/workflows): reusable quality and release workflows
- [`plugins/shipflow`](plugins/shipflow): plugin for Claude Code
- [`app`](app): sample shop that the pipeline runs on
- [Architecture](docs/ARCHITECTURE.md) and the original [requirements](docs/PRD.md)

## License

[MIT](LICENSE)
