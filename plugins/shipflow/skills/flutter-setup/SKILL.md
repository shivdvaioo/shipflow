---
name: flutter-setup
description: Set up ShipFlow in an existing Flutter app - list the screens to measure and add the check for pull requests. Use when the user wants to add ShipFlow, performance checks or a speed gate to a Flutter app, or when benchmark/main.dart is missing.
---

# Add ShipFlow to a Flutter app

The app's own code stays as it is.

1. In the folder with the app's `pubspec.yaml`, run `shipflow init`. It creates
   `benchmark/main.dart` and `.github/workflows/shipflow.yml`, and never
   overwrites a file.
2. **List the screens.** Read the app's router and choose three to six screens
   that people use most. Use the real routes:

   ```dart
   void main() => runShipflowBench(
     start: app.main,
     screens: [
       BenchScreen.link('orders', '/orders', home: '/'),
     ],
   );
   ```

   - No route: `BenchScreen(name, open: ..., close: ...)`.
   - A splash screen of its own, or a placeholder before the content: pass
     `ready:` with a future that completes when the content is there.
   - Login: start with a fake session or a test account. Ask the user which. Never
     write a real password or token into the file.
   - Prefer fake data. A real server makes the numbers jump. Never let the
     benchmark place orders, pay or send messages.
3. **Try it.** Run `dart analyze`, then call `profile_app`. Every screen has to
   appear in the report. Fix the benchmark until it does.
4. **Pull requests.** Go through `.github/workflows/shipflow.yml`: flavor, build
   arguments, and files that are not in git. Secrets belong in the repository's
   secrets, so tell the user which ones to add. Do not add them yourself.
5. **Leave it uncommitted** and show the user what is new. The first pull request
   has nothing to compare with, so the gate starts with the second.

Flavors, monorepos and code generation:
https://github.com/shivdvaioo/shipflow/blob/main/docs/ADOPTING.md
