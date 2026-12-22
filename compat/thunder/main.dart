import 'package:flutter/widgets.dart';
import 'package:shipflow_bench/shipflow_bench.dart';
import 'package:thunder/main.dart' as app;
import 'package:thunder/packages/ui/src/widgets/feedback/thunder_overlay.dart';
import 'package:thunder/src/features/settings/presentation/pages/about_settings_page.dart';
import 'package:thunder/src/features/settings/presentation/pages/behavior/gesture_settings_page.dart';

/// Benchmarks an app ShipFlow was not written for: Thunder, a published Lemmy
/// client with flavors and 170,000 lines of Dart. The app itself is not changed.
/// These screens need no account and no network.
void main() => runShipflowBench(
  start: app.main,
  screens: [
    _screen('about', const AboutSettingsPage()),
    _screen('gestures', const GestureSettingsPage()),
  ],
);

BenchScreen _screen(String name, Widget page) => BenchScreen(
  name,
  open: () => thunderNavigatorKey.currentState!.push(
    PageRouteBuilder<void>(pageBuilder: (_, _, _) => page),
  ),
  close: () => thunderNavigatorKey.currentState!.pop(),
);
