import 'package:shipflow_cli/src/profile/analyze.dart';
import 'package:shipflow_cli/src/profile/findings.dart';
import 'package:shipflow_cli/src/profile/low_end.dart';
import 'package:shipflow_cli/src/profile/model.dart';
import 'package:test/test.dart';

Profile profile({
  required List<Frame> frames,
  bool isEmulator = false,
  double? slowdown,
  List<StartupPhase> startup = const [],
}) => Profile(
  device: 'test',
  isEmulator: isEmulator,
  frameBudgetMs: 1000 / 60,
  slowdown: slowdown,
  startup: startup,
  screens: [
    ScreenProfile(
      name: 'cart',
      firstFrameMs: 40,
      frames: frames,
      cpu: CpuProfile(
        totalMs: 500,
        self: [],
        app: [(name: 'total', url: 'package:shop/cart.dart', ms: 7)],
        flame: FlameNode('all'),
      ),
      rebuilds: [],
      tracedFrames: 0,
    ),
  ],
  memory: MemoryProfile(
    heapBytes: 1,
    externalBytes: 1,
    processBytes: 1,
    cycles: 5,
    allocations: [],
    growth: [],
  ),
  size: [],
  requests: [],
);

void main() {
  const smooth = (buildMs: 5.0, rasterMs: 2.0);

  test('hitch ratio counts skipped refreshes per second', () {
    expect(hitchRatio([smooth, smooth], 10), 0);
    expect(hitchRatio(const [], 10), 0);
    // 9 frames on time, one that misses two refreshes: 20 of 120 ms are late.
    final frames = [
      for (var i = 0; i < 9; i++) smooth,
      (buildMs: 25.0, rasterMs: 2.0),
    ];
    expect(hitchRatio(frames, 10), closeTo(1000 * 20 / 120, 0.01));
    expect(hitchRatio([(buildMs: 2.0, rasterMs: 25.0)], 10, raster: false), 0);
  });

  test('estimates which screens stutter on a slower phone', () {
    final frames = [for (var i = 0; i < 20; i++) smooth];
    final row = estimateLowEnd(profile(frames: frames), 4).single;
    expect((row.lateNow, row.lateThen), (0, 20));
    expect(row.slowest?.ms, 28);

    expect(findProblems(profile(frames: frames)), isEmpty);
    final finding = findProblems(profile(frames: frames, slowdown: 4)).single;
    expect(finding.kind, 'low_end');
    expect(finding.evidence, contains('20 of 20 frames late, 0 are now'));
    expect(finding.advice, contains('total'));
  });

  test('ignores raster times of emulators', () {
    const frame = (buildMs: 1.0, rasterMs: 15.0);
    final emulator = profile(frames: [frame], isEmulator: true);
    expect(estimateLowEnd(emulator, 4).single.lateThen, 0);
    expect(estimateLowEnd(profile(frames: [frame]), 4).single.lateThen, 1);
  });

  test('splits the start into phases', () {
    const marks = {'main': 300000, 'build': 800000, 'shown': 900000};
    final phases = startupPhases(
      marks: marks,
      engineStart: 100000,
      platformMs: 1200,
    );
    expect([for (final p in phases) p.ms], [400, 200, 500, 100]);
    // Without the platform's own measurement the first part is unknown.
    expect(
      startupPhases(marks: marks, engineStart: 100000, platformMs: null),
      hasLength(3),
    );
    expect(
      startupPhases(marks: marks, engineStart: null, platformMs: 1200),
      isEmpty,
    );
  });

  test('blames a slow main()', () {
    final found = findProblems(
      profile(frames: [], startup: [(name: mainPhase, ms: 900)]),
    ).single;
    expect((found.kind, found.severity), ('startup', Severity.high));
  });
}
