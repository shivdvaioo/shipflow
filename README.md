<div align="center">

<img src="plugins/shipflow/.claude-plugin/icon.png" width="112" alt="">

# ShipFlow

**Find out why your Flutter app is slow, leaking or unsafe, down to the line.**<br>
Then stop it from happening again.

[![CI](https://github.com/shivdvaioo/shipflow/actions/workflows/ci.yml/badge.svg)](https://github.com/shivdvaioo/shipflow/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![Android and iOS](https://img.shields.io/badge/platform-Android%20%7C%20iOS-54c5f8.svg)

[Install](#install) · [Why](#why-you-need-it) · [What it does](#what-it-does) · [Claude Code](#why-a-claude-code-plugin) · [Proof](#does-it-really-work) · [Guide](docs/ADOPTING.md)

</div>

![Four findings, each with a file, a line and a suggested fix](docs/images/findings.png)

<sub>A real report about a screen of our sample app that was [built badly on purpose](app/lib/src/flaws.dart). Yours shows your own screens, functions and lines.</sub>

> **Works with any Flutter app:** shopping, travel, chat, banking, games with
> Flutter widgets. ShipFlow knows nothing about your app in advance. You name your
> screens, or just use the app while it records.

## Install

**Step 1. Install the command.** Needs [Flutter](https://docs.flutter.dev/get-started/install).

```sh
dart pub global activate --source git https://github.com/shivdvaioo/shipflow \
  --git-path packages/shipflow_cli
```

**Step 2. Choose how to use it.**

### With Claude Code

Type these two lines in Claude Code:

```
/plugin marketplace add shivdvaioo/shipflow
/plugin install shipflow@shipflow
```

Restart Claude Code in your app's folder and ask *"Why is my app slow?"*

<details>
<summary>Prefer the terminal?</summary>

```sh
claude plugin marketplace add shivdvaioo/shipflow
claude plugin install shipflow@shipflow
```

</details>

### In the terminal

```sh
cd my_app
shipflow scan                   # seconds, no device
shipflow security               # seconds, no device
shipflow record --device <id>   # from `flutter devices`
```

Use the app, press Enter, and open `profile/report.html`. If the `shipflow`
command is not found, add `~/.pub-cache/bin` to your `PATH`.

### On every pull request

Run `shipflow init`. The [guide](docs/ADOPTING.md) covers flavors, secrets, code
generation, monorepos and signed store releases from a git tag.

## Why you need it

**New features should not cost you the quality of your app.**

A small app is easy to keep fast: one person knows every screen. Then it grows.
More features, more packages, more people, and nobody can hold all of it in their
head. A change to the cart slows down the home screen, and the person who made it
never opens the home screen.

Apps rarely become slow in one day. Every release adds a little: a listener that
is never removed, a sort inside `build()`, one more service started in `main()`.
Each one passes review, because each one looks harmless, and it feels fine on a
developer's phone. Then the one-star reviews arrive, from people with cheaper
phones, and finding the cause means digging through months of changes.

The bigger the app, the less you can rely on people noticing. ShipFlow measures
every screen you list, on every pull request, so your team can keep building
features quickly and hear about a slowdown while the change is still small and
easy to fix.

| The problem | Without ShipFlow | With ShipFlow |
|---|---|---|
| **"The app is slow"** | Record in DevTools and read flame charts by hand | A ranked list: this function, this line, this much time |
| **Memory leaks** | Compare heap snapshots and guess who holds the object | What keeps it alive, where it was registered, and the missing line |
| **A pull request makes it slower** | Found out by users | The check turns red before the merge |
| **"Works on my phone"** | No cheap phone at hand | An estimate of what would stutter on a slower one |
| **Secrets and unsafe settings** | Found in an audit, or by someone else | A report in seconds, with fixes it can make for you |

DevTools is still the best place to explore one problem in depth. ShipFlow tells
you which problem to look at, and keeps watching when you don't.

## What it does

| Command | What you get | Needs a device |
|---|---|:-:|
| `shipflow scan` | Likely leaks, forgotten `dispose()` calls, slow lists | no |
| `shipflow security` | Who could attack your app and how, after the [OWASP Mobile Top 10](https://owasp.org/www-project-mobile-top-10/), with fixes that ask first | no |
| `shipflow record` | Profile of any app while you use it. No code changes | yes |
| `shipflow profile` | Every screen opened and measured for you, leaks included | yes |
| `shipflow compare-branches` | Whether a branch is faster or slower, with statistics | yes |
| `shipflow init` | A check on every pull request, set up for your app | no |

<details>
<summary><b>Everything it measures</b></summary>

| Area | Details |
|---|---|
| Startup | Time to first frame, split into system, Flutter engine, your `main()` and first screen, and on to a usable home |
| Screens | Time to first frame, and to real content |
| Frames | Build and raster times with percentiles, late frames, hitch ratio, 60 to 120 Hz |
| CPU | Flame graph and hottest functions, charged to the function of yours that caused them |
| Widgets | Rebuilds per widget and frame, intrinsic layout passes, offscreen layers |
| Memory | Leaks, growing lists, allocations, garbage collection, images decoded larger than shown |
| Traffic | HTTP requests, platform channel messages |
| Size | App size by Dart code, engine, assets and native code |
| Security | Secrets in the code, traffic and certificates, sign-in through the browser, links, web views, storage, encryption, Firebase rules, signing, vulnerable packages |
| Real traffic | Unencrypted requests, and tokens inside addresses, seen while the app runs |

</details>

![Frame times and a flame graph that shows only your own code](docs/images/frames.png)

**How would it feel on a cheap phone?** Add `--low-end`. This is
[Wonderous](https://github.com/gskinnerTeam/flutter-wonderous-app), a travel app
we did not write. Its timeline runs smoothly here, but would miss an estimated 93
of 96 frames on a phone four times slower:

![Table of late frames per screen, now and on a slower phone](docs/images/slow-phone.png)

## Why a Claude Code plugin?

An AI assistant that only reads your code guesses at what is
slow, and cannot tell whether its change helped. This gives it measurements:

1. **Find.** Claude scans the code and profiles the app on your device.
2. **Fix.** It gets the function, the line and the reason, not just "it's slow".
3. **Prove.** It measures again and shows what is gone and what is new.

[Install it](#with-claude-code), open your app in Claude Code and ask:

> Why is my app slow?

> Find the memory leaks and fix the worst one.

> Is this app safe to release?

Claude then picks one of these skills, or you type its name:

| Skill | What Claude does |
|---|---|
| `/shipflow:flutter-health` | Checks the whole app and says what to fix first |
| `/shipflow:flutter-optimize` | Measures, changes one thing, measures again, and undoes what did not help |
| `/shipflow:flutter-leaks` | Finds leaks, fixes them and proves they are gone |
| `/shipflow:flutter-security` | Follows sign-in, network, links, web views, storage and payments the way an attacker would, then fixes and proves it |
| `/shipflow:flutter-release-check` | Go or no-go for a release, with proof for each check |
| `/shipflow:flutter-setup` | Adds ShipFlow to your app and lists your screens |

They tell Claude to change one thing at a time, claim nothing it did not measure,
never loosen a limit to make a check pass, and not commit or push unless you ask.

Everything runs on your machine, and ShipFlow sends nothing to a server of its
own. Claude reads the reports like any other file you share with it. Other tools
that speak the Model Context Protocol can use `shipflow mcp`.

## Does it really work?

A [self-test](.github/workflows/self-test.yml) checks the check. It compares a
build with itself, then with a copy that starts 300 ms slower. Startup time in a
run of 22 December 2026, medians of 20 cold starts per build:

| Comparison | Base | Head | Change | 95% interval | Result |
|---|--:|--:|--:|:-:|---|
| Same build twice | 1514 ms | 1533 ms | +1.3% | −4.0% … +7.7% | ✅ passes |
| 300 ms slower | 1424 ms | 1650 ms | +15.8% | +5.2% … +22.2% | ❌ blocked |

Most setups compare a pull request with numbers stored earlier on a different
machine. ShipFlow runs both builds on the same emulator, taking turns, and fails
only if the difference is large and statistically clear.
[How it decides](docs/ARCHITECTURE.md#how-the-gate-decides).

It was also tried on apps we did not write:

- **[Wonderous](https://github.com/gskinnerTeam/flutter-wonderous-app)**, about 30
  packages: `record` profiled it unmodified and listed 19 things to look at, among
  them a timeline that misses the frame budget in 9 of 53 frames. `scan` pointed
  to controllers that are never disposed.
- **Big published apps**, code checks only:
  [Ente Photos](https://github.com/ente-io/ente),
  [Invoice Ninja](https://github.com/invoiceninja/admin-portal),
  [Open Food Facts](https://github.com/openfoodfacts/smooth-app),
  [Thunder](https://github.com/thunder-app/thunder) and
  [Immich](https://github.com/immich-app/immich), 70,000 to 450,000 lines each.
  Both checks together took 7 seconds or less per app. The first run also raised
  hundreds of false alarms, because large apps clean up in ways ShipFlow did not
  know. It knows them now, and results still need a look before you act on them.

## What runs where

| | Android phone | Android emulator | iPhone, iPad | iOS simulator |
|---|:-:|:-:|:-:|:-:|
| Startup, frames, CPU | ✅\* | ✅ relative only | ✅\* | – |
| Leaks, rebuilds, requests | ✅\* | ✅ | ✅\* | ✅ |
| Pull request check | – | ✅ | – | – |

\* **Not yet tried on physical devices.** All results so far come from emulators
and simulators, and the store upload has not been tried with real accounts.
ShipFlow is young: if something fails on your phone, please
[open an issue](https://github.com/shivdvaioo/shipflow/issues).

- iOS simulators cannot run optimized builds, so speed is left out there instead
  of printing misleading numbers.
- `scan` and `security` read code. Their results are leads to check, and no
  replacement for a penetration test.
- Battery use is not measured.

## In this repository

- [`packages/shipflow_cli`](packages/shipflow_cli): the `shipflow` command
- [`packages/shipflow_bench`](packages/shipflow_bench): opens and times screens inside the app
- [`.github/workflows`](.github/workflows): reusable quality and release workflows
- [`plugins/shipflow`](plugins/shipflow): plugin for Claude Code
- [`app`](app): sample shop that the pipeline runs on
- [Architecture](docs/ARCHITECTURE.md) and the original [requirements](docs/PRD.md)

## License

[MIT](LICENSE)
