import 'dart:math';

import 'model.dart';

enum Severity { high, medium, low }

/// One thing worth fixing, with the evidence and a way to fix it.
class Finding {
  const Finding(
    this.kind,
    this.severity,
    this.title, {
    required this.evidence,
    required this.advice,
    this.screen,
  });

  /// Stable id: jank, cpu, rebuild, leak, asset, slow_request, ...
  final String kind;
  final Severity severity;
  final String title;
  final String evidence;
  final String advice;
  final String? screen;

  Map<String, dynamic> toJson() => {
    'kind': kind,
    'severity': severity.name,
    'title': title,
    'evidence': evidence,
    'advice': advice,
    'screen': screen,
  };
}

/// Rule-based review of a profile, most severe first.
List<Finding> findProblems(Profile profile) => [
  for (final screen in profile.screens) ...[
    if (profile.hasRealTimings) ...[..._jank(screen, profile), ..._cpu(screen)],
    ..._rebuilds(screen),
    ..._rendering(screen),
  ],
  ..._leaks(profile.memory),
  ..._images(profile.images),
  ..._size(profile.size),
  ..._network(profile.requests),
]..sort((a, b) => a.severity.index.compareTo(b.severity.index));

Iterable<Finding> _jank(ScreenProfile screen, Profile profile) sync* {
  final frames = screen.frames;
  if (frames.length < 5) return;
  final budget = profile.frameBudgetMs;

  Finding? check(
    String kind,
    String thread,
    Iterable<double> times,
    String advice,
  ) {
    final slow = times.where((ms) => ms > budget).length;
    final share = slow / frames.length;
    if (slow < 2 || share < 0.05) return null;
    return Finding(
      kind,
      share > 0.2 ? Severity.high : Severity.medium,
      '$thread misses the frame budget on ${screen.name}',
      screen: screen.name,
      evidence:
          '$slow of ${frames.length} frames over ${_ms(budget)}, '
          'worst ${_ms(times.reduce(max))}.',
      advice: advice,
    );
  }

  final build = check(
    'jank',
    'Build and layout',
    frames.map((f) => f.buildMs),
    'Open the flame graph for this screen: move heavy work out of build(), '
        'split large widgets, and use lazy lists (ListView.builder).',
  );
  if (build != null) yield build;

  // Emulators rasterize in software, so their raster times say little.
  if (profile.isEmulator) return;
  final raster = check(
    'raster_jank',
    'Rasterization',
    frames.map((f) => f.rasterMs),
    'Look for saveLayer triggers (Opacity, ShaderMask, clips with antialiasing), '
        'large blurs and images decoded far above their display size.',
  );
  if (raster != null) yield raster;
}

Iterable<Finding> _cpu(ScreenProfile screen) sync* {
  final total = screen.cpu.totalMs;
  for (final f in screen.cpu.app.take(3)) {
    if (f.ms < 8 || f.ms / total < 0.1) continue;
    yield Finding(
      'cpu',
      f.ms >= 50 ? Severity.high : Severity.medium,
      '${f.name} is expensive on ${screen.name}',
      screen: screen.name,
      evidence:
          '${_ms(f.ms)} per visit, '
          '${(f.ms / total * 100).toStringAsFixed(0)}% of the CPU time (${f.url}).',
      advice: screen.name == 'startup'
          ? 'Defer it until after the first frame, or do it only when needed.'
          : 'Cache the result or compute it once outside build(). Move pure '
                'computation above a few milliseconds to Isolate.run().',
    );
  }
}

Iterable<Finding> _rebuilds(ScreenProfile screen) sync* {
  if (screen.tracedFrames < 10) return;
  // Widgets nested in each other rebuild equally often and have one cause.
  final groups = <List<Rebuild>>[];
  for (final r in screen.rebuilds.where((r) => r.isApp)) {
    if (r.frames / screen.tracedFrames < 0.5 || r.builds < 20) continue;
    final last = groups.lastOrNull?.first;
    if (last != null &&
        r.frames == last.frames &&
        r.builds >= last.builds * 0.99) {
      groups.last.add(r);
    } else {
      groups.add([r]);
    }
  }
  for (final group in groups) {
    final r = group.first;
    final others = group.skip(1).map((r) => r.widget).join(', ');
    yield Finding(
      'rebuild',
      Severity.medium,
      '${r.widget} rebuilds in most frames on ${screen.name}',
      screen: screen.name,
      evidence:
          '${r.builds} builds, in ${r.frames} of ${screen.tracedFrames} frames'
          '${others.isEmpty ? '' : ', together with $others'}.',
      advice:
          'Listen lower in the tree (ListenableBuilder around the part that '
          'changes), pass static subtrees as `child`, and make them const.',
    );
  }
}

Iterable<Finding> _rendering(ScreenProfile screen) sync* {
  final frames = max(screen.tracedFrames, 1);
  if (screen.saveLayers >= 20 && screen.saveLayers / frames >= 1) {
    yield Finding(
      'save_layer',
      Severity.medium,
      'Offscreen layers in most frames on ${screen.name}',
      screen: screen.name,
      evidence: '${screen.saveLayers} saveLayer calls in $frames frames.',
      advice:
          'Replace Opacity around images and text with a translucent color or '
          'FadeTransition, and Clip.antiAliasWithSaveLayer with hardEdge.',
    );
  }
  for (final i in screen.intrinsics) {
    if (i.count < 50 || i.count / frames < 2) continue;
    yield Finding(
      'intrinsics',
      Severity.medium,
      '${i.name} is measured twice on ${screen.name}',
      screen: screen.name,
      evidence:
          '${i.count} intrinsic size passes in $frames frames, ${_ms(i.ms)}.',
      advice:
          'Avoid IntrinsicHeight and IntrinsicWidth in lists and animations. '
          'Give the children a fixed size or write a custom layout.',
    );
  }
  for (final c in screen.channels.where((c) => c.count >= 100)) {
    yield Finding(
      'channel',
      Severity.low,
      'Chatty platform channel ${c.name} on ${screen.name}',
      screen: screen.name,
      evidence: '${c.count} messages in one visit.',
      advice: 'Send one larger message, or cache the answer in Dart.',
    );
  }
}

Iterable<Finding> _images(List<ImageUse> images) sync* {
  for (final i in images) {
    final waste = i.decodedBytes - i.shownBytes;
    if (waste < 1024 * 1024 || i.decodedBytes < 2 * i.shownBytes) continue;
    yield Finding(
      'oversized_image',
      waste > 8 * 1024 * 1024 ? Severity.high : Severity.medium,
      'Image decoded too large: ${i.source.split('/').last}',
      evidence:
          'Decoded at ${i.decoded}, shown at ${i.shown}: '
          '${(waste / 1024 / 1024).toStringAsFixed(1)} MB wasted.',
      advice: 'Pass cacheWidth or cacheHeight, or load a smaller file.',
    );
  }
}

Iterable<Finding> _leaks(MemoryProfile memory) sync* {
  // One per visit is the signature of a leak; caches grow once and stop.
  if (memory.cycles == 0) return; // A recording visits nothing repeatedly.
  for (final g in memory.growth.where((g) => g.isApp)) {
    if (g.instances < memory.cycles) continue;
    yield Finding(
      'leak',
      Severity.high,
      '${g.type} is leaking',
      evidence:
          '${g.instances} more live instances after ${memory.cycles} visits '
          'and a garbage collection.',
      advice:
          'Something still references it: remove listeners, cancel timers and '
          'stream subscriptions, and dispose controllers in dispose().',
    );
  }
}

Iterable<Finding> _size(List<SizeEntry> size) sync* {
  const advice =
      'Convert images to WebP at the size they are shown, subset fonts, '
      'or download it on demand.';
  String kb(int bytes) => '${(bytes / 1024).toStringAsFixed(0)} KB';
  final assets = [
    for (final e in size)
      if (e.group == 'Assets' && e.bytes >= 300 * 1024) e,
  ]..sort((a, b) => b.bytes.compareTo(a.bytes));
  final (huge, large) = (
    assets.where((e) => e.bytes > 1024 * 1024),
    assets.where((e) => e.bytes <= 1024 * 1024),
  );
  for (final e in huge) {
    yield Finding(
      'asset',
      Severity.medium,
      'Large asset ${e.path.split('/').last}',
      evidence: '${kb(e.bytes)} in the app (${e.path}).',
      advice: advice,
    );
  }
  if (large.isEmpty) return;
  final total = large.fold(0, (sum, e) => sum + e.bytes);
  yield Finding(
    'asset',
    Severity.low,
    large.length == 1
        ? 'Large asset ${large.first.path.split('/').last}'
        : '${large.length} assets between 300 KB and 1 MB',
    evidence:
        '${kb(total)} in the app, starting with '
        '${large.take(3).map((e) => e.path).join(', ')}.',
    advice: advice,
  );
}

Iterable<Finding> _network(List<HttpCall> requests) sync* {
  final byUrl = <String, List<HttpCall>>{};
  for (final r in requests) {
    byUrl.putIfAbsent('${r.method} ${r.url}', () => []).add(r);
  }
  for (final MapEntry(key: call, value: calls) in byUrl.entries) {
    final slowest = calls.map((c) => c.ms).reduce(max);
    if (slowest >= 1000) {
      yield Finding(
        'slow_request',
        Severity.medium,
        'Slow request $call',
        evidence: 'Up to ${_ms(slowest)}.',
        advice:
            'Cache the response, shrink the payload or show stale data first.',
      );
    }
    final failed = calls.where((c) => (c.status ?? 0) >= 400).length;
    if (failed > 0) {
      yield Finding(
        'failed_request',
        Severity.medium,
        'Failing request $call',
        evidence: '$failed of ${calls.length} calls returned an error status.',
        advice: 'Fix the call, or stop making it.',
      );
    }
  }
}

String _ms(double v) => '${v.toStringAsFixed(1)} ms';

/// Drops findings matching one of [rules], each `kind` or `kind:text`, where
/// text is part of the title.
List<Finding> withoutIgnored(List<Finding> findings, List<String> rules) => [
  for (final f in findings)
    if (!rules.any((rule) {
      final [kind, ...text] = rule.split(':');
      return kind == f.kind &&
          '${f.title} ${f.evidence}'.contains(text.join(':'));
    }))
      f,
];

/// Short version for a pull request comment.
String findingsMarkdown(List<Finding> findings) {
  if (findings.isEmpty) return '### 🔍 Profiler found nothing to fix\n';
  const icons = {
    Severity.high: '🔴',
    Severity.medium: '🟠',
    Severity.low: '🟡',
  };
  return [
    '### 🔍 Profiler: ${findings.length} thing${findings.length == 1 ? '' : 's'} to look at',
    '',
    for (final f in findings.take(10))
      '- ${icons[f.severity]} **${f.title}** · ${f.evidence}  \n  _${f.advice}_',
    if (findings.length > 10)
      '- … and ${findings.length - 10} more in the report',
    '',
  ].join('\n');
}
