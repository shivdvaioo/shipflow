import 'dart:math';

import 'analyze.dart';
import 'low_end.dart';
import 'model.dart';
import 'source.dart';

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
    this.source,
  });

  /// Stable id: jank, cpu, rebuild, leak, asset, slow_request, ...
  final String kind;
  final Severity severity;
  final String title;
  final String evidence;
  final String advice;
  final String? screen;

  /// The line in the app's code to look at first.
  final SourceLine? source;

  Map<String, dynamic> toJson() => {
    'kind': kind,
    'severity': severity.name,
    'title': title,
    'evidence': evidence,
    'advice': advice,
    'screen': screen,
    if (source case final at?)
      'source': {'file': at.file, 'line': at.line, 'code': at.code},
  };
}

/// Rule-based review of a profile, most severe first.
/// Pass the app's [source] to get the lines behind the findings.
List<Finding> findProblems(
  Profile profile, {
  AppSource source = const AppSource({}),
}) => [
  for (final screen in profile.screens) ...[
    if (profile.hasRealTimings) ...[
      ..._jank(screen, profile),
      ..._cpu(screen, source),
    ],
    ..._rebuilds(screen, source),
    ..._rendering(screen, source),
  ],
  if (profile.hasRealTimings) ...[
    ..._startup(profile, source),
    ..._lowEnd(profile, source),
  ],
  ..._leaks(profile.memory, source),
  ..._growing(profile.memory, source),
  ..._undisposed(profile.memory, source),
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

Iterable<Finding> _cpu(ScreenProfile screen, AppSource source) sync* {
  final total = screen.cpu.totalMs;
  for (final f in screen.cpu.app.take(3)) {
    if (f.ms < 8 || f.ms / total < 0.1) continue;
    yield Finding(
      'cpu',
      f.ms >= 50 ? Severity.high : Severity.medium,
      '${f.name} is expensive on ${screen.name}',
      screen: screen.name,
      source: source.functionNamed(f.name, f.url),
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

Iterable<Finding> _rebuilds(ScreenProfile screen, AppSource source) sync* {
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
      source: source.classNamed(r.widget.split('<').first),
      evidence:
          '${r.builds} builds, in ${r.frames} of ${screen.tracedFrames} frames'
          '${others.isEmpty ? '' : ', together with $others'}.',
      advice:
          'Listen lower in the tree (ListenableBuilder around the part that '
          'changes), pass static subtrees as `child`, and make them const.',
    );
  }
}

Iterable<Finding> _startup(Profile profile, AppSource source) sync* {
  // An emulator spends most of this time on itself.
  if (profile.isEmulator) return;
  for (final phase in profile.startup) {
    if (phase.name == mainPhase && phase.ms >= 300) {
      yield Finding(
        'startup',
        phase.ms >= 800 ? Severity.high : Severity.medium,
        'main() delays the first frame',
        screen: 'startup',
        source: source.functionNamed('main', 'package:app/main.dart'),
        evidence:
            '${_ms(phase.ms)} from the start of main() to the first build.',
        advice:
            'Await only what the first screen needs, run independent setup '
            'together with Future.wait, and start analytics and similar '
            'services after the first frame.',
      );
    }
    if (phase.name == systemPhase && phase.ms >= 1000) {
      yield Finding(
        'startup',
        Severity.medium,
        'Native code delays the start',
        screen: 'startup',
        evidence: '${_ms(phase.ms)} before the Flutter engine started.',
        advice:
            'Look for plugins and SDKs that initialize themselves in '
            'Application.onCreate, content providers or the app delegate, and '
            'start them later.',
      );
    }
  }
}

Iterable<Finding> _lowEnd(Profile profile, AppSource source) sync* {
  final slowdown = profile.slowdown;
  if (slowdown == null) return;
  for (final s in estimateLowEnd(profile, slowdown)) {
    final share = s.lateThen / s.frames;
    if (s.lateThen < 2 || share < 0.05 || s.lateThen <= s.lateNow) continue;
    final slowest = s.slowest;
    yield Finding(
      'low_end',
      share > 0.2 ? Severity.medium : Severity.low,
      '${s.screen} would stutter on a slow phone',
      screen: s.screen,
      source: slowest == null
          ? null
          : source.functionNamed(slowest.name, slowest.url),
      evidence:
          'Estimate for a phone ${slowdown.toStringAsFixed(slowdown % 1 == 0 ? 0 : 1)}× '
          'slower than this device: ${s.lateThen} of ${s.frames} frames late, '
          '${s.lateNow} are now.',
      advice: slowest == null || slowest.ms < lowEndBudgetMs
          ? 'Build less per frame: smaller widgets, lazy lists, const.'
          : 'Start with ${slowest.name}, which would take '
                '${_ms(slowest.ms)} per visit.',
    );
  }
}

final _intrinsicWidgets = RegExp(r'\bIntrinsic(?:Height|Width)\(');

/// Widgets that draw through an offscreen buffer.
final _saveLayerWidgets = RegExp(
  r'\b(?:Opacity|ShaderMask|BackdropFilter|ColorFiltered)\(|'
  r'\bClip\.antiAliasWithSaveLayer\b',
);

Iterable<Finding> _rendering(ScreenProfile screen, AppSource source) sync* {
  final widgets = [
    for (final r in screen.rebuilds)
      if (r.isApp) r.widget,
  ];
  final frames = max(screen.tracedFrames, 1);
  if (screen.saveLayers >= 20 && screen.saveLayers / frames >= 1) {
    yield Finding(
      'save_layer',
      Severity.medium,
      'Offscreen layers in most frames on ${screen.name}',
      screen: screen.name,
      evidence: '${screen.saveLayers} saveLayer calls in $frames frames.',
      source: source.usedIn(widgets, _saveLayerWidgets),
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
      // The trace names the child that is measured, not the widget asking.
      source: source.usedIn(widgets, _intrinsicWidgets),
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

Iterable<Finding> _leaks(MemoryProfile memory, AppSource source) sync* {
  // One per visit is the signature of a leak; caches grow once and stop.
  if (memory.cycles == 0) return; // A recording visits nothing repeatedly.
  final leaks = [
    for (final g in memory.growth)
      if (g.isApp && g.instances >= memory.cycles) g,
  ];
  final types = {for (final g in leaks) g.type};
  // An object held by another leaked one goes away together with it. Two that
  // hold each other are both kept.
  bool isConsequence(String type) =>
      (memory.holders[type]?.types ?? const {}).any(
        (t) =>
            t != type &&
            types.contains(t) &&
            !(memory.holders[t]?.types.contains(type) ?? false),
      );
  for (final g in leaks) {
    if (isConsequence(g.type)) continue;
    final holder = memory.holders[g.type];
    final alsoHeld = [
      for (final t in types)
        if (t != g.type &&
            isConsequence(t) &&
            memory.holders[t]!.types.contains(g.type))
          t,
    ];
    final causes = source.leakCauses(g.type);
    // The callback seen in memory tells which registration it was.
    final proven = holder?.callback == null
        ? null
        : causes.where((c) => c.callback == holder!.callback).firstOrNull;
    final cause = proven ?? causes.firstOrNull;
    yield Finding(
      'leak',
      // Without a cause in the code it may as well be content still on screen.
      cause == null ? Severity.medium : Severity.high,
      cause == null ? '${g.type} may be leaking' : '${g.type} is leaking',
      evidence: [
        '${g.instances} more live instances after ${memory.cycles} visits '
            'and a garbage collection.',
        if (holder != null && holder.path.isNotEmpty)
          'Kept alive by ${holder.path}.',
        if (alsoHeld.isNotEmpty) 'It also keeps ${alsoHeld.join(', ')}.',
      ].join(' '),
      source: cause?.at ?? source.classNamed(g.type),
      advice: cause == null
          ? 'Fine if a screen that is still open shows it, such as a list that '
                'loaded more. Otherwise remove listeners, cancel timers and '
                'stream subscriptions, and dispose controllers in dispose().'
          : proven != null
          ? cause.fix
          : 'Possible cause: ${cause.fix}',
    );
  }
}

Iterable<Finding> _growing(MemoryProfile memory, AppSource source) sync* {
  for (final g in memory.growing) {
    yield Finding(
      'growing',
      Severity.medium,
      '${g.name} keeps growing',
      source: source.fieldNamed(g.name),
      evidence:
          '${g.before} entries before and ${g.after} after ${memory.cycles} '
          'visits to every screen.',
      advice:
          'It lives as long as the app. Limit its size, clear it when leaving '
          'the screen, or keep it in an object that goes away.',
    );
  }
}

Iterable<Finding> _undisposed(MemoryProfile memory, AppSource source) sync* {
  for (final u in memory.undisposed) {
    final file = u.url.split('/').skip(1).join('/');
    yield Finding(
      'not_disposed',
      Severity.medium,
      '${u.type} is never disposed',
      source: source.at(u.url, u.line),
      evidence:
          '${u.count} created at lib/$file:${u.line} in ${memory.cycles} '
          'visits, none of them disposed.',
      advice: 'Keep it in a field and call dispose() on it in dispose().',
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
    final uri = Uri.tryParse(calls.first.url);
    if (uri != null && uri.scheme == 'http' && !_isLocal(uri.host)) {
      yield Finding(
        'cleartext_request',
        Severity.high,
        'Unencrypted request $call',
        evidence: 'Sent over http:// while the app was running.',
        advice:
            'Use https://. Anyone on the same network can read and change it.',
      );
    }
    final exposed = {for (final c in calls) ...c.exposed};
    if (exposed.isNotEmpty) {
      yield Finding(
        'secret_in_request',
        Severity.medium,
        'Confidential data in the address of $call',
        evidence: 'The address contains ${exposed.join(', ')}.',
        advice:
            'Send it in the Authorization header or in the body. Servers and '
            'proxies write addresses to their logs.',
      );
    }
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

bool _isLocal(String host) =>
    !host.contains('.') ||
    RegExp(
      r'^(?:127\.|10\.|192\.168\.|172\.(?:1[6-9]|2\d|3[01])\.)|\.local$',
    ).hasMatch(host);

String _ms(double v) => '${v.toStringAsFixed(1)} ms';

/// Drops findings matching one of [rules], each `kind` or `kind:text`, where
/// text is part of the title.
List<Finding> withoutIgnored(List<Finding> findings, List<String> rules) => [
  for (final f in findings)
    if (!rules.any((rule) => matches(f, rule))) f,
];

/// Whether [f] is of the kind in [rule], `kind` or `kind:part of the text`.
bool matches(Finding f, String rule) {
  final [kind, ...text] = rule.split(':');
  return kind == f.kind &&
      '${f.title} ${f.evidence} ${f.advice}'.contains(text.join(':'));
}

/// What changed between two profiles of the same screens, else null.
String? changesSince(Map<String, dynamic> before, Map<String, dynamic> after) {
  Object? scope(Map<String, dynamic> profile) => [
    profile['device'],
    for (final s in profile['screens'] as List) (s as Map)['name'],
  ].join('\n');
  if (scope(before) != scope(after)) return null;
  Set<String> titles(Map<String, dynamic> profile) => {
    for (final f in profile['findings'] as List) (f as Map)['title'] as String,
  };
  final old = titles(before), now = titles(after);
  final fixed = old.difference(now), added = now.difference(old);
  return [
    '#### Since the last profile',
    '',
    if (fixed.isEmpty && added.isEmpty) '- The same findings as before',
    for (final title in fixed) '- ✅ Gone: $title',
    for (final title in added) '- 🆕 New: $title',
    '',
  ].join('\n');
}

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
      [
        '- ${icons[f.severity]} **${f.title}** · ${f.evidence}  ',
        if (f.source case final at?) '  `${at.file}:${at.line}` `${at.code}`  ',
        '  _${f.advice}_',
      ].join('\n'),
    if (findings.length > 10)
      '- … and ${findings.length - 10} more in the report',
    '',
  ].join('\n');
}
