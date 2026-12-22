import 'package:vm_service/vm_service.dart';

import 'model.dart';

/// A time range on the VM timeline clock, in microseconds.
typedef Window = ({int from, int to});

bool isAppUrl(String? url, Set<String> appPackages) =>
    url != null && appPackages.any((p) => url.startsWith('package:$p/'));

/// Aggregates CPU [batches] of the same screen into one averaged profile.
CpuProfile analyzeCpu(
  List<CpuSamples> batches, {
  required Set<String> appPackages,
}) {
  final flame = FlameNode('all');
  final self = <String, FunctionCost>{};
  final app = <String, FunctionCost>{};

  for (final batch in batches) {
    final functions = [
      for (final f in batch.functions ?? <ProfileFunction>[])
        (
          name: functionName(f.function),
          url: f.resolvedUrl ?? '',
          isApp: isAppUrl(f.resolvedUrl, appPackages),
        ),
    ];
    final ms = (batch.samplePeriod ?? 1000) / 1000 / batches.length;

    void charge(
      Map<String, FunctionCost> to,
      ({String name, String url, bool isApp}) f,
    ) {
      final key = '${f.url}#${f.name}';
      to[key] = (name: f.name, url: f.url, ms: (to[key]?.ms ?? 0) + ms);
    }

    for (final sample in batch.samples ?? <CpuSample>[]) {
      // Innermost function first.
      final stack = [for (final i in sample.stack ?? <int>[]) functions[i]];
      if (stack.isEmpty) continue;
      charge(self, stack.first);
      final owner = stack.where((f) => f.isApp).firstOrNull;
      if (owner != null) charge(app, owner);

      var node = flame..ms += ms;
      for (final f in stack.reversed) {
        node = node.children.putIfAbsent(
          f.name,
          () => FlameNode(f.name, isApp: f.isApp),
        )..ms += ms;
      }
    }
  }

  List<FunctionCost> ranked(Map<String, FunctionCost> costs) =>
      costs.values.toList()..sort((a, b) => b.ms.compareTo(a.ms));
  return CpuProfile(
    totalMs: flame.ms,
    self: ranked(self),
    app: ranked(app),
    flame: flame,
  );
}

/// `Class.method` for Dart functions, including the parents of closures.
String functionName(Object? function) => switch (function) {
  FuncRef(:final name, :final owner) => switch (owner) {
    ClassRef(name: final type?) when type.isNotEmpty && type != '::' =>
      '$type.$name',
    FuncRef() => '${functionName(owner)}.$name',
    _ => name ?? '?',
  },
  NativeFunction(:final name) => name ?? 'native',
  _ => '?',
};

/// Counts widget builds inside [window] from a timeline recorded with
/// `profileWidgetBuilds` on. [frameStarts] tells which frame a build is in.
({List<Rebuild> rebuilds, int frames}) analyzeRebuilds(
  List<Map<String, dynamic>> events,
  Window window, {
  required List<int> frameStarts,
  required Set<String> appClasses,
}) {
  final builds = <String, int>{};
  final framesWith = <String, Set<int>>{};
  final stacks = <Object?, List<String>>{};
  final starts = [
    for (final t in frameStarts)
      if (t >= window.from && t <= window.to) t,
  ]..sort();
  var frame = 0; // Number of frames started so far.

  bool isBuildScope(String name) => name.startsWith('BUILD');
  final ordered = events.where((e) => e['ts'] is int).toList()
    ..sort((a, b) => (a['ts'] as int).compareTo(b['ts'] as int));
  for (final event in ordered) {
    final at = event['ts'] as int;
    if (at < window.from || at > window.to) continue;
    while (frame < starts.length && starts[frame] <= at) {
      frame++;
    }
    final stack = stacks.putIfAbsent(event['tid'], () => []);
    switch (event['ph']) {
      case 'B':
        final name = event['name'] as String;
        if (!isBuildScope(name) && stack.any(isBuildScope)) {
          builds[name] = (builds[name] ?? 0) + 1;
          framesWith.putIfAbsent(name, () => {}).add(frame);
        }
        stack.add(name);
      case 'E' when stack.isNotEmpty:
        stack.removeLast();
    }
  }

  final rebuilds = [
    for (final MapEntry(key: name, value: count) in builds.entries)
      (
        widget: name,
        isApp: appClasses.contains(name.split('<').first),
        builds: count,
        frames: framesWith[name]!.length,
      ),
  ]..sort((a, b) => b.builds.compareTo(a.builds));
  return (rebuilds: rebuilds, frames: starts.length);
}

/// Milliseconds inside [window] spent collecting garbage.
double analyzeGc(List<Map<String, dynamic>> events, Window window) {
  // Top-level collection events; the others are phases nested inside them.
  const roots = {
    'CollectNewGeneration',
    'CollectOldGeneration',
    'EvacuateNewGeneration',
    'StartConcurrentMark',
  };
  final started = <(Object?, Object?), int>{};
  var micros = 0;
  for (final event in events) {
    if (!roots.contains(event['name'])) continue;
    final at = event['ts'] as int;
    if (at < window.from || at > window.to) continue;
    final key = (event['tid'], event['name']);
    switch (event['ph']) {
      case 'X':
        micros += event['dur'] as int? ?? 0;
      case 'B':
        started[key] = at;
      case 'E':
        micros += at - (started.remove(key) ?? at);
    }
  }
  return micros / 1000;
}

/// Classes with more live instances in [after] than in [before].
List<Growth> analyzeGrowth(
  AllocationProfile before,
  AllocationProfile after, {
  required Set<String> appPackages,
}) {
  final baseline = {
    for (final c in before.members ?? <ClassHeapStats>[]) _classKey(c): c,
  };
  final growth = <Growth>[];
  for (final c in after.members ?? <ClassHeapStats>[]) {
    final old = baseline[_classKey(c)];
    final instances = (c.instancesCurrent ?? 0) - (old?.instancesCurrent ?? 0);
    if (instances <= 0) continue;
    growth.add((
      type: c.classRef?.name ?? '?',
      isApp: isAppUrl(c.classRef?.library?.uri, appPackages),
      instances: instances,
      bytes: (c.bytesCurrent ?? 0) - (old?.bytesCurrent ?? 0),
    ));
  }
  return growth..sort((a, b) => b.bytes.compareTo(a.bytes));
}

/// Allocation totals since the last reset.
List<Allocation> analyzeAllocations(
  AllocationProfile profile, {
  required Set<String> appPackages,
}) => [
  for (final c in profile.members ?? <ClassHeapStats>[])
    if ((c.accumulatedSize ?? 0) > 0)
      (
        type: c.classRef?.name ?? '?',
        isApp: isAppUrl(c.classRef?.library?.uri, appPackages),
        bytes: c.accumulatedSize!,
        instances: c.instancesAccumulated ?? 0,
      ),
]..sort((a, b) => b.bytes.compareTo(a.bytes));

String _classKey(ClassHeapStats c) =>
    '${c.classRef?.library?.uri}#${c.classRef?.name}';

/// Total PSS in bytes from `dumpsys meminfo <package>`.
int parsePss(String meminfo) {
  final match = RegExp(r'TOTAL(?: PSS)?:?\s+(\d+)').firstMatch(meminfo);
  return match == null ? 0 : int.parse(match[1]!) * 1024;
}
