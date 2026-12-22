import 'dart:math';

import 'model.dart';

/// Milliseconds of delay per second of animation, Apple's "hitch time ratio".
/// Below 5 is good; from 10 on it is hard to miss.
///
/// A frame that needs more than its budget on either thread stays away for one
/// or more screen refreshes. [raster] is false where raster times are not real.
double hitchRatio(List<Frame> frames, double budgetMs, {bool raster = true}) {
  if (frames.isEmpty) return 0;
  var late = 0.0;
  for (final f in frames) {
    final ms = raster ? max(f.buildMs, f.rasterMs) : f.buildMs;
    late += max(0, (ms / budgetMs).ceil() - 1) * budgetMs;
  }
  return 1000 * late / (frames.length * budgetMs + late);
}

/// What a screen would be like on a slower phone.
typedef LowEndScreen = ({
  String screen,
  int frames,
  int lateNow,
  int lateThen,
  double hitchNow,
  double hitchThen,
  FunctionCost? slowest,
});

/// Cheap phones have 60 Hz displays, whatever the measured device has.
const lowEndBudgetMs = 1000 / 60;

/// Estimates every screen on a phone [slowdown] times slower than the measured
/// one. It scales CPU and raster time only. Memory pressure, slow storage and
/// thermal throttling come on top on a real phone.
List<LowEndScreen> estimateLowEnd(Profile profile, double slowdown) {
  final raster = !profile.isEmulator;
  int late(List<Frame> frames, double budget) => frames
      .where((f) => max(f.buildMs, raster ? f.rasterMs : 0) > budget)
      .length;
  return [
    for (final s in profile.screens)
      if (s.frames.isNotEmpty)
        () {
          final slower = [
            for (final f in s.frames)
              (buildMs: f.buildMs * slowdown, rasterMs: f.rasterMs * slowdown),
          ];
          final top = s.cpu.app.firstOrNull;
          return (
            screen: s.name,
            frames: s.frames.length,
            lateNow: late(s.frames, profile.frameBudgetMs),
            lateThen: late(slower, lowEndBudgetMs),
            hitchNow: hitchRatio(
              s.frames,
              profile.frameBudgetMs,
              raster: raster,
            ),
            hitchThen: hitchRatio(slower, lowEndBudgetMs, raster: raster),
            slowest: top == null
                ? null
                : (name: top.name, url: top.url, ms: top.ms * slowdown),
          );
        }(),
  ];
}
