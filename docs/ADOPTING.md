# Using ShipFlow in your app

## 1. Describe your screens

Add the helper to `pubspec.yaml`:

```yaml
dev_dependencies:
  shipflow_bench:
    git:
      url: https://github.com/shivdvaioo/shipflow
      path: packages/shipflow_bench
```

Create `benchmark/main.dart`. It is a second entry point, so nothing from it
ends up in the app you ship:

```dart
import 'package:flutter/material.dart';
import 'package:my_app/app.dart';
import 'package:shipflow_bench/shipflow_bench.dart';

void main() {
  final navigator = GlobalKey<NavigatorState>();
  runShipflowBench(
    start: () => runApp(MyApp(navigatorKey: navigator)),
    screens: [
      BenchScreen(
        'settings',
        open: () => navigator.currentState!.pushNamed('/settings'),
        close: () => navigator.currentState!.pop(),
        // Optional: what a user does there. Profiled, but not gated.
        use: () => Future.delayed(const Duration(seconds: 1)),
      ),
    ],
  );
}
```

Use fake data where you can. A benchmark that waits for a real server measures
the server.

## 2. Add the workflow

```yaml
# .github/workflows/quality.yml
name: Quality
on: pull_request
permissions:
  contents: read
  pull-requests: write
jobs:
  quality:
    uses: shivdvaioo/shipflow/.github/workflows/flutter-quality.yml@main
    with:
      application-id: com.example.my_app
      base-ref: ${{ github.event.pull_request.base.sha }}
```

Pin a tag or commit instead of `main`, and pass the same value as
`shipflow-ref`. All options are listed at the top of
[`flutter-quality.yml`](../.github/workflows/flutter-quality.yml). The first
pull request has no benchmark to compare with and is not gated.

## 3. Profile on your machine

```sh
dart pub global activate --source git https://github.com/shivdvaioo/shipflow \
  --git-path packages/shipflow_cli

flutter build apk --profile -t benchmark/main.dart
shipflow profile --apk build/app/outputs/flutter-apk/app-profile.apk \
  --package com.example.my_app
```

This installs the build on the connected device, replacing the installed app
**and its data**. Open `profile/report.html` when it is done.

## 4. Release from a tag

Copy [`release.yml`](../.github/workflows/release.yml), `android/fastlane`,
`ios/fastlane` and both `Gemfile`s, take over the `signingConfigs` block from
[`build.gradle.kts`](../app/android/app/build.gradle.kts), and replace the
application ids. Then add the secrets for the stores you use:

| Secret | For |
|---|---|
| `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` | Android signing |
| `PLAY_SERVICE_ACCOUNT_JSON` | Google Play upload |
| `APPLE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_PRIVATE_KEY` | TestFlight upload |
| `MATCH_GIT_URL`, `MATCH_GIT_BASIC_AUTHORIZATION`, `MATCH_PASSWORD` | iOS signing with fastlane match |
| `RELEASE_WEBHOOK_URL` | Optional Slack or Discord message |

iOS also needs the repository variable `IOS_RELEASE` set to `true`. Google Play
needs the first bundle of a new app uploaded by hand.

The build number is the workflow's run number. Re-running a release reuses it,
and the stores reject a number they have already seen, so push a new tag.
