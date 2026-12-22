# Using ShipFlow in your app

Three levels, each useful on its own. None of them changes your app's code.

| You want | You do |
|---|---|
| To find out why a screen is slow | `shipflow record`, no setup |
| Repeatable reports | `shipflow init` and a list of routes |
| Pull requests that cannot get slower | Commit the workflow `init` created |

Install the tool once:

```sh
dart pub global activate --source git https://github.com/shivdvaioo/shipflow \
  --git-path packages/shipflow_cli
```

## Record any app

```sh
cd my_app
shipflow record --device "My iPhone"
```

This builds your normal app in profile mode. Go to the slow screen, press
Enter, use it, press Enter again, and open `profile/report.html`. Arguments
after `--` go to `flutter run`, for example `-- --flavor dev`. To attach to an
app that is already running in profile mode, pass `--uri` with the VM service
address that `flutter run` prints, and start that app with
`--endless-trace-buffer` so that busy recordings stay complete.

## 1. Describe your screens

```sh
cd my_app        # in a monorepo: the folder with the app's pubspec.yaml
shipflow init
```

`init` reads the application id, flavors, pinned Flutter version and routes, and
creates `benchmark/main.dart` and `.github/workflows/shipflow.yml`. It never
overwrites a file. Then list your screens:

```dart
void main() => runShipflowBench(
  start: app.main, // your real main(), with everything it sets up
  screens: [
    BenchScreen.link('orders', '/orders', home: '/'),
  ],
);
```

Links go through the same path as deep links, so they work with named routes,
go_router and other routers. For screens without a route use
`BenchScreen(name, open: ..., close: ...)`, as the [sample app](../app/benchmark/main.dart)
does. Add `use:` to scroll or tap while profiling.

If your app needs a login, start it with a test account or a fake session:
`start: () { useFakeSession(); return app.main(); }`.

If your app shows its own splash screen first, pass `ready:` to
`runShipflowBench` with a future that completes when home has its content. The
time from tapping the icon to a usable home is then gated as `startup.ready`,
and screens are only opened after it.

If a screen shows a placeholder first, pass `ready` with a future that
completes when the content is there. That adds a second gated metric,
`screen.<name>.ready`.

Use fake data where you can. A benchmark that waits for a real server measures
the server.

## 2. Turn on the workflow

Commit the generated `.github/workflows/shipflow.yml`.

`shipflow init --ref v1.0.0` pins a tag or commit instead of `main`. All options
are listed at the top of
[`flutter-quality.yml`](../.github/workflows/flutter-quality.yml). The first
pull request has no benchmark to compare with and is not gated.

### Any branch, on demand

The generated workflow also has a button: **Actions > ShipFlow > Run workflow**.
Choose the branch to test and type the branch, tag or commit to compare it with.
The result is in the summary of the run. GitHub shows the button once the
workflow is on your default branch.

Once a week it also compares with the code from 30 days ago, to catch many small
slowdowns that pass one by one. Remove `schedule` if you do not want that.

The same on your machine, with an Android emulator or phone connected:

```sh
shipflow compare-branches main my-branch
shipflow compare-branches main             # your uncommitted changes
```

Both versions are built in temporary checkouts, so yours is not
touched. Files that are not in git are missing there; copy them with `--setup`:

```sh
shipflow compare-branches main my-branch --package com.example.my_app.staging \
  --setup 'cp "$SHIPFLOW_APP/.env" .' -- --flavor staging
```

Both branches need `benchmark/main.dart`. To find out why one of them is slow,
check it out and run `shipflow profile` or `shipflow record`.

### Larger apps

```yaml
    with:
      application-id: com.example.my_app.staging
      flavor: staging
      build-args: --dart-define-from-file=config/ci.json
      setup: |
        base64 --decode <<< "$SETUP_SECRETS" > android/app/google-services.json
        dart run build_runner build --delete-conflicting-outputs
      launch-timeout: 120
      test-devices: '[{"api": 29, "profile": "Nexus 5X"}, {"api": 35, "profile": "pixel_tablet"}]'
      profile-args: --fail-on leak --ignore "rebuild:Ticker"
    secrets:
      SETUP_SECRETS: ${{ secrets.GOOGLE_SERVICES_BASE64 }}
```

`setup` runs in the app folder before every build. Pull requests from forks do
not receive secrets, so it has to cope with an empty value if you accept them.

By default the profiler only informs. `--fail-on` turns kinds of findings into
errors, and `--ignore` hides ones you have accepted. The kinds are `jank`,
`raster_jank`, `startup`, `low_end`, `growing`, `not_disposed`, `cpu`, `rebuild`, `leak`, `save_layer`, `intrinsics`,
`oversized_image`, `channel`, `asset`, `slow_request`, `failed_request`,
`cleartext_request` and `secret_in_request`.

`ios: true` adds a run on an iOS simulator with the integration tests, leaks
and rebuilds. Simulators cannot run profile builds, so speed is not measured.

## 3. Profile on your machine

```sh
shipflow profile --device "My iPhone"   # any name from `flutter devices`
```

Open `profile/report.html` when it is done. `profile/profile.json` has the same
data for scripts and coding agents.

Use a real phone for speed. An iPhone has to be unlocked, in developer mode, and
your Xcode signing has to work for `flutter run --profile`.

CI passes a prebuilt APK instead (`--apk`, `--package`). That reinstalls the
app, so on a physical device that already has it, ShipFlow stops and asks for
`--replace-app` rather than deleting its data.

### Slow phones

Most problems of cheap phones are invisible on a fast one. Add `--low-end` to
`profile` or `record`:

```sh
shipflow record --device <id> --low-end                # 4 times slower
shipflow record --device <id> --low-end --slowdown 2.5
```

The report then estimates how many frames each screen would miss on a phone that
much slower than yours, and which function to start with. It scales CPU and
drawing time only, so it is a hint where to look. For real numbers connect a
cheap phone.

In CI, `low-end: true` profiles on an emulator with Android 9 and 2 GB of memory.
It covers the OpenGL renderer that Flutter uses on phones without Vulkan, and
leaks and crashes under little memory, but not the speed of a real cheap phone.

On Android phones that support it, `--fixed-speed` keeps the processors at one
speed during `bench`, `compare-branches` and `profile --apk`, which makes results
steadier.

### Without a device

```sh
shipflow scan       # likely leaks, forgotten dispose() calls, slow lists
shipflow security   # secrets, storage, connections, signing, settings
```

Both read the code in seconds. `scan` reports what looks wrong; only `profile`
proves a leak. Silence a line with `// shipflow:ignore`.

`security` follows the [OWASP Mobile Top 10](https://owasp.org/www-project-mobile-top-10/)
and writes `security/report.html`. It sorts what it finds by who could use it:
anyone on the internet, someone on the same network, someone who sends a link,
another app, or someone with the phone. Besides the code it reads the Android and
iOS settings and Firebase rules.

`profile` and `record` add what only shows up at run time: requests that really go
out unencrypted, and tokens inside addresses. Reports name the parameter, never
the value.

In a terminal `security` offers to make the fixes it
can: turning off backups and unencrypted traffic, and adding encrypted storage.
It shows each change and asks first. `--online` also looks up known
vulnerabilities of your packages, for which it sends their names and versions to
[osv.dev](https://osv.dev). It never prints the secrets it finds.

It reads the app only. Your server's rules decide who gets which data, and a
penetration test finds what no code review can. Test those too.

In CI both appear in the summary. `security-fail-on: high` blocks the pull
request.

### Fixing a leak

A leak finding names what keeps the object alive, the line that caused it and
the missing clean-up. After fixing it, run the same command again: the summary
starts with what is gone and what is new since the last profile.

Lists that keep growing in static fields and long-lived objects are reported by
name. Controllers that are never disposed only show up in debug builds: on an iOS
simulator, or anywhere with `shipflow profile --device <id> --debug`. For widget
tests, Flutter has [leak_tracker](https://pub.dev/packages/leak_tracker).

### With an AI coding tool

For Claude Code there is a [plugin](../plugins/shipflow/README.md).

`shipflow mcp` gives any tool that supports the Model Context Protocol five
abilities: scan the code, check its security, profile the app, record it, and
compare two versions. It can find a
problem, change the code, and then prove with a measurement that the change
helped. Without the plugin, in the app folder:

```sh
claude mcp add shipflow -- shipflow mcp
```

If your builds need extra files or arguments, fix them here; the tool cannot
change them: `shipflow mcp --setup 'cp "$SHIPFLOW_APP/.env" .' -- --flavor dev`.
It does start builds of your project, so use it only on code you trust.

## 4. Release from a tag

```yaml
# .github/workflows/release.yml
name: Release
on:
  push:
    tags: ["v*.*.*"]
permissions:
  contents: write
  id-token: write
  attestations: write
jobs:
  release:
    uses: shivdvaioo/shipflow/.github/workflows/flutter-release.yml@main
    with:
      artifact-name: my-app
      application-id: com.example.my_app
      ios-bundle-id: com.example.myApp # leave out to skip iOS
      environment: production # optional: add reviewers to it in the settings
    secrets: inherit
```

Copy `android/fastlane`, `ios/fastlane` and both `Gemfile`s from
[`app`](../app), and take over the `signingConfigs` block from
[`build.gradle.kts`](../app/android/app/build.gradle.kts). Then add the secrets
for the stores you use:

| Secret | For |
|---|---|
| `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` | Android signing |
| `PLAY_SERVICE_ACCOUNT_JSON` | Google Play upload |
| `APPLE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_PRIVATE_KEY` | TestFlight upload |
| `MATCH_GIT_URL`, `MATCH_GIT_BASIC_AUTHORIZATION`, `MATCH_PASSWORD` | iOS signing with fastlane match |
| `RELEASE_WEBHOOK_URL` | Optional Slack or Discord message |

Google Play needs the first bundle of a new app uploaded by hand. The iOS lane
signs one target; apps with extensions need their profiles added to it.

Dart code is obfuscated by default. Keep the `android-symbols` artifact of each
release: without it, crash stack traces cannot be read.

The build number is the workflow's run number. Re-running a release reuses it,
and the stores reject a number they have already seen, so push a new tag.
