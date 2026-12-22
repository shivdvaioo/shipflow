# ShipFlow: PRD

## One-liner
A reusable release automation pipeline for Flutter apps: every pull request is
tested and benchmarked, and every git tag ships signed builds to both stores.

## Problem
Flutter teams lose time to manual releases (versioning, signing, uploads) and
only notice startup-time regressions after users complain. Small teams rarely
have a perf gate in CI.

## Goals
- G1: One git tag produces signed Android and iOS builds uploaded to Play internal track and TestFlight.
- G2: Every PR runs static analysis, unit tests and integration tests.
- G3: Every PR measures screen startup time and fails if it regresses beyond a threshold.
- G4: Any Flutter repo can adopt it by copying a small set of files.

## Non-goals
- Not a hosted service or a CLI product.
- No support for web/desktop targets in v1.
- No production store release (stops at internal track / TestFlight).

## Users
- Solo developers and small Flutter teams.
- You, as CI for VaultKit and PulseBand.

## Functional requirements
| ID  | Requirement | Priority |
|-----|-------------|----------|
| F1  | PR workflow: `flutter analyze`, `flutter test` with coverage | Must |
| F2  | PR workflow: integration tests on an Android emulator | Must |
| F3  | PR workflow: startup benchmark in profile mode, result posted as PR comment | Must |
| F4  | Perf gate: fail when startup exceeds baseline by more than a configurable % | Must |
| F5  | Tag workflow: auto version from tag (`v1.2.3` -> versionName, build number from run number) | Must |
| F6  | Tag workflow: Fastlane builds, signs and uploads Android (AAB) | Must |
| F7  | Tag workflow: Fastlane builds, signs and uploads iOS (IPA) using match or API key | Should |
| F8  | Changelog generated from commit messages since last tag | Should |
| F9  | Baseline auto-updates when a PR merges to main | Should |
| F10 | Slack/Discord notification on release success or failure | Could |

## Non-functional requirements
- PR pipeline finishes in under 15 minutes.
- Secrets only in GitHub encrypted secrets; nothing sensitive in the repo.
- Benchmark noise handled: median of N runs, not a single run.

## Success metrics
- Release from tag to TestFlight/internal track with zero manual steps.
- Perf gate catches a deliberately introduced 300 ms startup regression in a demo PR.
- Adoption test: VaultKit example app uses ShipFlow with under 30 minutes of setup.

## Risks
| Risk | Mitigation |
|------|------------|
| Emulator benchmarks are noisy | Median of 5 runs, generous threshold (10-15%), same runner type |
| iOS signing needs a paid Apple account | Ship Android end-to-end first; document iOS, enable when account available |
| macOS runner minutes are expensive | Run iOS job only on tags, not PRs |

## Deliverables
- Sample Flutter app (3 screens)
- `.github/workflows/pr.yml`, `release.yml`
- `fastlane/` for Android and iOS
- Benchmark script + comparison tool
- README with diagram, setup guide, and screenshots of the gate passing/failing
