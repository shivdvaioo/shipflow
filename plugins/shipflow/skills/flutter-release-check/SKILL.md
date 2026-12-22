---
name: flutter-release-check
description: Decide whether a Flutter app is ready for production with ShipFlow - security, leaks, speed against the last release and the state of the build - and give a clear go or no-go. Use before a release of a Flutter app, or when the user asks whether it is safe or ready to ship.
---

# Is this Flutter app ready to release?

This skill checks and reports. It does not fix, tag, push, sign or upload
anything.

1. **State.** Run `git status` and find the version in `pubspec.yaml` and the last
   release tag. Say if there is uncommitted work: it would not be in the release.
2. **Quality.** Run `dart analyze`. Look up the last CI run of this commit if you
   can (`gh run list --commit <sha>`). Follow the project's own rules about
   running tests.
3. **Security.** Call `check_security` and confirm each result in the code. If the
   app has accounts or payments and never had a full review, recommend
   `/shipflow:flutter-security` and list it as not checked. Offer
   `shipflow security --online` for known vulnerabilities of packages: it sends
   package names and versions to osv.dev, so ask first.
4. **Leaks and speed,** with a device: `profile_app` with `low_end` set to true.
5. **Against the last release,** with an Android device: `compare_branches` with
   that tag as the base. Ask first, it takes ten minutes or more. The tag needs a
   `benchmark/main.dart` too.

## The answer

Start with one line: **Go**, **Go with known risks**, or **No-go**.

No-go if any of these is confirmed: a secret in the code, a high security risk, a
proven leak on a screen people open often, a clear slowdown against the last
release, a failing build or test.

| Check | Result | Proof |
|---|---|---|

A check you did not run is **not checked**. It never counts as passed, and a
"Go" has to name what was not checked. ShipFlow does not replace a penetration
test, a check of the server's access rules or a try on real phones. Never print a
secret. Tell the user to revoke it, since deleting it from the code is not enough.
