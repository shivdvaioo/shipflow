import 'package:vm_service/vm_service.dart';

import 'model.dart';

/// A time range on the VM timeline clock, in microseconds.
typedef Window = ({int from, int to});

bool isAppUrl(String? url, Set<String> appPackages) =>
    url != null && appPackages.any((p) => url.startsWith('package:$p/'));

/// Aggregates CPU [batches] into one profile, averaged over [visits] (one per
/// batch by default).
CpuProfile analyzeCpu(
  List<CpuSamples> batches, {
  required Set<String> appPackages,
  Set<String> libraries = const {},
  int? visits,
}) {
  final flame = FlameNode('all');
  final self = <String, FunctionCost>{};
  final app = <String, FunctionCost>{};

  for (final batch in batches) {
    final functions = [
      for (final f in batch.functions ?? <ProfileFunction>[])
        () {
          final url = packageUrl(
            f.resolvedUrl ?? '',
            appPackages: appPackages,
            libraries: libraries,
          );
          return (
            name: functionName(f.function),
            url: url,
            isApp: isAppUrl(url, appPackages),
          );
        }(),
    ];
    final ms = (batch.samplePeriod ?? 1000) / 1000 / (visits ?? batches.length);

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

/// Turns the file path that compiled builds report for app code back into its
/// `package:` address, using the [libraries] the app is known to contain.
String packageUrl(
  String url, {
  required Set<String> appPackages,
  required Set<String> libraries,
}) {
  if (url.startsWith('org-dartlang-sdk:')) return url.split('/').last;
  if (!url.startsWith('file:')) return url;
  for (
    var at = url.indexOf('/lib/');
    at >= 0;
    at = url.indexOf('/lib/', at + 1)
  ) {
    for (final package in appPackages) {
      final candidate = 'package:$package/${url.substring(at + 5)}';
      if (libraries.contains(candidate)) return candidate;
    }
  }
  return url.split('/').last;
}

/// Splits the time to the first frame. [engineStart] and the marks from the app
/// share the timeline clock. [platformMs] is the whole start as the operating
/// system saw it, if it measures that.
List<StartupPhase> startupPhases({
  required Map<String, dynamic>? marks,
  required int? engineStart,
  required double? platformMs,
}) {
  if (marks == null || engineStart == null) return const [];
  final main = marks['main'] as int;
  final build = marks['build'] as int, shown = marks['shown'] as int;
  if (engineStart > main || main > build || build > shown) return const [];
  final flutterMs = (shown - engineStart) / 1000;
  return [
    if (platformMs != null && platformMs > flutterMs)
      (name: systemPhase, ms: platformMs - flutterMs),
    (name: 'Flutter engine', ms: (main - engineStart) / 1000),
    (name: mainPhase, ms: (build - main) / 1000),
    (name: 'First screen', ms: (shown - build) / 1000),
    if (marks['ready'] case final int ready when ready > shown)
      (name: 'Splash until home is ready', ms: (ready - shown) / 1000),
  ];
}

const systemPhase = 'System and native code';
const mainPhase = 'Your main()';

/// Condenses a path from a leaked object to a garbage collection root to the
/// holders a developer can recognize, nearest last.
Holder describeHolder(RetainingPath path) {
  final steps = <String>[];
  final types = <String>{};
  String? callback;
  for (final element in (path.elements ?? <RetainingObject>[]).skip(1)) {
    final field = element.parentField is String
        // The VM appends a library key to private names: `_listeners@123`.
        ? '.${'${element.parentField}'.split('@').first}'
        : '';
    switch (element.value) {
      case InstanceRef(:final closureFunction?):
        final name = closureFunction.name;
        if (name != null && !name.startsWith('<')) callback ??= name;
        steps.add('${functionName(closureFunction)}()');
      case InstanceRef(kind: 'List' || 'Map' || 'Set'):
        break; // The object that owns the collection says more.
      case InstanceRef(classRef: ClassRef(name: final type?)):
        types.add(type);
        if (!type.startsWith('_Closure')) steps.add('$type$field');
      case FieldRef(:final name?):
        steps.add('static $name');
      default:
        break; // Contexts and other VM internals.
    }
  }
  return Holder(
    path: steps.take(3).toList().reversed.join(' → '),
    callback: callback,
    types: types,
  );
}

/// `Class.method` for Dart functions, including the parents of closures.
String functionName(Object? function) => switch (function) {
  FuncRef(:final name, :final owner) => switch (owner) {
    ClassRef(name: final type?) when type.isNotEmpty && type != '::' =>
      '$type.$name',
    // Closures count towards the function they are written in.
    FuncRef() when name == '<anonymous closure>' => functionName(owner),
    // A method passed as a callback is owned by the method itself.
    FuncRef(name: final outer) when outer == name => functionName(owner),
    FuncRef() => '${functionName(owner)}.$name',
    _ => name ?? '?',
  },
  // Unresolved native code looks like `[Native] /data/app/.../libx.so+0x1f`.
  NativeFunction(:final name) => (name ?? 'native').split('/').last,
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

/// Counts trace events inside [window] whose name [label] maps to a name,
/// longest total first. Handles synchronous (B/E) and asynchronous (b/e) spans.
List<Counted> countSpans(
  List<Map<String, dynamic>> events,
  Window window,
  String? Function(String name) label,
) {
  final counts = <String, int>{};
  final micros = <String, int>{};
  final open = <Object?, List<(String?, int)>>{};
  final ordered = events.where((e) => e['ts'] is int).toList()
    ..sort((a, b) => (a['ts'] as int).compareTo(b['ts'] as int));
  for (final event in ordered) {
    final at = event['ts'] as int;
    if (at < window.from || at > window.to) continue;
    final phase = event['ph'];
    if (phase == 'X') {
      if (label('${event['name']}') case final name?) {
        counts[name] = (counts[name] ?? 0) + 1;
        micros[name] = (micros[name] ?? 0) + (event['dur'] as int? ?? 0);
      }
      continue;
    }
    // Async spans may overlap, so they are matched by id instead of nesting.
    final async = phase == 'b' || phase == 'e';
    final key = async ? 'async ${event['id']}' : event['tid'];
    final stack = open.putIfAbsent(key, () => []);
    if (phase == 'B' || phase == 'b') {
      stack.add((label('${event['name']}'), at));
    } else if ((phase == 'E' || phase == 'e') && stack.isNotEmpty) {
      final (name, start) = stack.removeLast();
      if (name == null) continue;
      counts[name] = (counts[name] ?? 0) + 1;
      micros[name] = (micros[name] ?? 0) + at - start;
    }
  }
  return [
    for (final MapEntry(key: name, value: count) in counts.entries)
      (name: name, count: count, ms: micros[name]! / 1000),
  ]..sort((a, b) => b.count.compareTo(a.count));
}

String? saveLayerSpan(String name) =>
    name == 'Canvas::saveLayer' ? 'saveLayer' : null;

String? intrinsicsSpan(String name) => name.endsWith(' intrinsics')
    ? name.substring(0, name.length - ' intrinsics'.length)
    : null;

String? channelSpan(String name) {
  const prefix = 'Platform Channel send ';
  return name.startsWith(prefix) ? name.substring(prefix.length) : null;
}

/// Merges `Flutter.ImageSizesForFrame` events, keeping the largest use of each
/// image.
List<ImageUse> analyzeImages(Iterable<Map<String, dynamic>> events) {
  final images = <String, ImageUse>{};
  String pixels(Map<String, dynamic> size) =>
      '${(size['width'] as num).round()} × ${(size['height'] as num).round()}';
  for (final event in events) {
    for (final info in event.values.whereType<Map<String, dynamic>>()) {
      // Queries of image URLs may hold tokens, and reports get shared.
      final source = '${info['source']}'.split('?').first;
      final shownBytes = (info['displaySizeInBytes'] as num).toInt();
      if (shownBytes <= (images[source]?.shownBytes ?? -1)) continue;
      images[source] = (
        source: source,
        shown: pixels(info['displaySize'] as Map<String, dynamic>),
        decoded: pixels(info['imageSize'] as Map<String, dynamic>),
        shownBytes: shownBytes,
        decodedBytes: (info['decodedSizeInBytes'] as num).toInt(),
      );
    }
  }
  return images.values.toList()
    ..sort((a, b) => b.decodedBytes.compareTo(a.decodedBytes));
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
