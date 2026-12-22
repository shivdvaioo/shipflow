# ShipFlow: Architecture

## Overview

```
 Pull request                                 Git tag v1.2.3
      |                                              |
      v                                              v
+-------------------- pr.yml -----------+   +----------- release.yml -----------+
| 1. analyze + unit tests (ubuntu)      |   | 1. derive version from tag        |
| 2. integration tests (Android emu)    |   | 2. android job (ubuntu)           |
| 3. startup benchmark (profile mode)   |   |      fastlane android beta        |
| 4. compare vs baseline -> gate        |   | 3. ios job (macos)                |
| 5. comment results on PR              |   |      fastlane ios beta            |
+---------------------------------------+   | 4. changelog + GitHub Release     |
                                            +-----------------------------------+
        main branch merge -> baseline.yml updates perf/baseline.json
```

## Repository layout

```
shipflow/
  app/                         sample Flutter app
    lib/
    integration_test/
      app_test.dart            user-journey tests
      startup_perf_test.dart   benchmark driver
    test_driver/
      perf_driver.dart         writes timeline summary JSON
  perf/
    baseline.json              committed baseline per screen
    compare.dart               reads result + baseline, exits non-zero on regression
  android/fastlane/Fastfile
  ios/fastlane/Fastfile
  .github/workflows/
    pr.yml
    release.yml
    baseline.yml
  docs/
```

## Components

### 1. PR workflow (`pr.yml`)
- **analyze-test job** (ubuntu): `flutter pub get`, `flutter analyze`, `flutter test --coverage`. Cache pub and Gradle.
- **integration job** (ubuntu + KVM): boots an Android emulator via `reactivecircus/android-emulator-runner`, runs `flutter test integration_test/app_test.dart`.
- **perf job**: same emulator, runs the benchmark (below) 5 times, takes the median, runs `compare.dart`, posts a markdown table as a PR comment.

### 2. Startup benchmark
- Uses `integration_test` with `IntegrationTestWidgetsFlutterBinding` and `traceAction` / `watchPerformance` to record a timeline in **profile mode** (`flutter drive --profile`).
- Measures per screen: time from navigation start to first frame rendered, plus average and worst frame build time.
- App startup: time to first frame from process launch (from `flutter run --trace-startup --profile`, which writes `start_up_info.json`).
- Output: `perf/result.json`:
  ```json
  { "app_startup_ms": 812, "screens": { "home": 143, "detail": 96, "cart": 121 } }
  ```

### 3. Perf gate (`perf/compare.dart`)
- Inputs: `result.json`, `baseline.json`, threshold (default 12%).
- For each metric: `delta = (result - baseline) / baseline`.
- Exit code 1 if any metric exceeds threshold; prints a table either way.
- `baseline.yml` reruns the benchmark on merge to main and commits the new baseline.

### 4. Release workflow (`release.yml`)
- Trigger: tag matching `v*.*.*`.
- Version: `versionName` from tag, `versionCode`/build number from `github.run_number`.
- **Android**: decode keystore from secret (base64) -> `fastlane android beta` -> `flutter build appbundle` -> `upload_to_play_store(track: 'internal')` with a service-account JSON secret.
- **iOS** (macOS runner): App Store Connect API key secret -> `fastlane match` (readonly) or automatic signing with API key -> `flutter build ipa` -> `upload_to_testflight`.
- Changelog: `git log <prev-tag>..HEAD --pretty` grouped by conventional-commit type; attached to a GitHub Release.

## Secrets
| Secret | Used by |
|--------|---------|
| `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` | Android signing |
| `PLAY_SERVICE_ACCOUNT_JSON` | Play upload |
| `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_PRIVATE_KEY` | TestFlight upload |
| `MATCH_PASSWORD`, `MATCH_GIT_TOKEN` | iOS signing (if using match) |

## Key decisions
- **Fastlane over raw scripts**: store upload and signing are solved problems there; the interesting part of this project is the perf gate.
- **Median of 5 on emulator**: real devices would be more accurate but need a device farm; document this limitation honestly in the README.
- **Baseline in git**: simple, reviewable, and the history shows performance over time.
- **iOS only on tags**: keeps macOS runner cost low.

## Build steps
1. Sample app + integration tests locally.
2. `pr.yml` analyze/test job.
3. Emulator integration job.
4. Benchmark + `compare.dart` locally, then in CI.
5. PR comment + gate; open a demo PR with a deliberate regression and screenshot the failure.
6. Android Fastlane lane + `release.yml`.
7. iOS lane (when an Apple developer account is available).
8. README, diagram, screenshots.

## Verify before relying on
Action versions, Fastlane action names and Flutter perf APIs change between
releases. Check the current docs for `integration_test` performance profiling
and for the emulator runner action when you start.
