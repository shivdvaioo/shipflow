import 'package:flutter_native_splash/flutter_native_splash.dart';
import 'package:shipflow_bench/shipflow_bench.dart';
import 'package:wonders/common_libs.dart';

/// Benchmarks an app ShipFlow was not written for: gskinner's Wonderous, with
/// asynchronous startup behind a native splash screen, GoRouter, dependency
/// injection and about 30 plugins.
void main() {
  final splash = WidgetsFlutterBinding.ensureInitialized();

  BenchScreen screen(String name, String Function() path) => BenchScreen(
    name,
    open: () => appRouter.go(path()),
    close: () => appRouter.go(ScreenPaths.home),
  );

  runShipflowBench(
    // The same steps as Wonderous' own main().
    start: () async {
      FlutterNativeSplash.preserve(widgetsBinding: splash);
      GoRouter.optionURLReflectsImperativeAPIs = true;
      registerSingletons();
      runApp(WondersApp());
      await appLogic.bootstrap();
      // Skip the introduction that a fresh install shows.
      settingsLogic.hasCompletedOnboarding.value = true;
      appRouter.go(ScreenPaths.home);
      FlutterNativeSplash.remove();
    },
    screens: [
      screen(
        'details',
        () => ScreenPaths.wonderDetails(WonderType.colosseum, tabIndex: 0),
      ),
      screen(
        'gallery',
        () => ScreenPaths.wonderDetails(WonderType.colosseum, tabIndex: 1),
      ),
      screen('timeline', () => '${ScreenPaths.home}/timeline?type=colosseum'),
    ],
  );
}
