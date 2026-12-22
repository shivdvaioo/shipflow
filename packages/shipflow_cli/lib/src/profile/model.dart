import 'low_end.dart';

/// Everything `shipflow profile` learned about one build.
class Profile {
  Profile({
    required this.device,
    required this.isEmulator,
    this.hasRealTimings = true,
    required this.frameBudgetMs,
    required this.screens,
    required this.memory,
    required this.size,
    required this.requests,
    this.images = const [],
    this.startup = const [],
    this.slowdown,
  });

  final String device;
  final bool isEmulator;

  /// False on the iOS simulator, which only runs debug builds. Times are then
  /// neither reported nor judged.
  final bool hasRealTimings;
  final double frameBudgetMs;

  /// Startup first, then every benchmark screen.
  final List<ScreenProfile> screens;
  final MemoryProfile memory;
  final List<SizeEntry> size;
  final List<HttpCall> requests;
  final List<ImageUse> images;

  /// Where the time to the first frame went, in order.
  final List<StartupPhase> startup;

  /// Set to also estimate a phone this many times slower.
  final double? slowdown;

  Map<String, dynamic> toJson() => {
    'schema': 1,
    'device': device,
    'isEmulator': isEmulator,
    'hasRealTimings': hasRealTimings,
    'frameBudgetMs': frameBudgetMs,
    'startup': [
      for (final p in startup) {'name': p.name, 'ms': p.ms},
    ],
    if (slowdown case final factor? when hasRealTimings)
      'lowEnd': {
        'slowdown': factor,
        'screens': [
          for (final s in estimateLowEnd(this, factor))
            {
              'name': s.screen,
              'frames': s.frames,
              'lateNow': s.lateNow,
              'lateThen': s.lateThen,
              'hitchNow': s.hitchNow,
              'hitchThen': s.hitchThen,
              'slowest': s.slowest?.name,
              'slowestMs': s.slowest?.ms,
            },
        ],
      },
    'screens': [
      for (final s in screens)
        {
          ...s.toJson(),
          'hitch': hitchRatio(s.frames, frameBudgetMs, raster: !isEmulator),
        },
    ],
    'memory': memory.toJson(),
    'size': [
      for (final e in size)
        {'group': e.group, 'path': e.path, 'bytes': e.bytes},
    ],
    'requests': [
      for (final r in requests)
        {
          'method': r.method,
          'url': r.url,
          'status': r.status,
          'ms': r.ms,
          'exposed': r.exposed,
        },
    ],
    'images': [
      for (final i in images)
        {
          'source': i.source,
          'shown': i.shown,
          'decoded': i.decoded,
          'shownBytes': i.shownBytes,
          'decodedBytes': i.decodedBytes,
        },
    ],
  };
}

class ScreenProfile {
  ScreenProfile({
    required this.name,
    required this.firstFrameMs,
    required this.frames,
    required this.cpu,
    required this.rebuilds,
    required this.tracedFrames,
    this.gcMs = 0,
    this.saveLayers = 0,
    this.intrinsics = const [],
    this.channels = const [],
  });

  final String name;
  final double? firstFrameMs;
  final List<Frame> frames;
  final CpuProfile cpu;
  final List<Rebuild> rebuilds;

  /// Frames in the traced pass, the denominator for [Rebuild.frames].
  final int tracedFrames;

  /// Time spent in garbage collection during the traced visit.
  final double gcMs;

  /// Offscreen buffers the renderer had to allocate in the traced visit.
  final int saveLayers;

  /// Extra measuring passes by render object, e.g. from IntrinsicHeight.
  final List<Counted> intrinsics;

  /// Messages between Dart and native code by channel and method.
  final List<Counted> channels;

  Map<String, dynamic> toJson() => {
    'name': name,
    'firstFrameMs': firstFrameMs,
    'frames': [
      for (final f in frames) {'build': f.buildMs, 'raster': f.rasterMs},
    ],
    'cpu': cpu.toJson(),
    'rebuilds': [
      for (final r in rebuilds)
        {
          'widget': r.widget,
          'app': r.isApp,
          'builds': r.builds,
          'frames': r.frames,
        },
    ],
    'tracedFrames': tracedFrames,
    'gcMs': gcMs,
    'saveLayers': saveLayers,
    'intrinsics': [
      for (final i in intrinsics)
        {'name': i.name, 'count': i.count, 'ms': i.ms},
    ],
    'channels': [
      for (final c in channels) {'name': c.name, 'count': c.count, 'ms': c.ms},
    ],
  };
}

typedef StartupPhase = ({String name, double ms});

typedef Frame = ({double buildMs, double rasterMs});

/// How often a widget class was built, and in how many distinct frames.
typedef Rebuild = ({String widget, bool isApp, int builds, int frames});

typedef Counted = ({String name, int count, double ms});

/// An image as decoded in memory and as shown, sizes in physical pixels.
typedef ImageUse = ({
  String source,
  String shown,
  String decoded,
  int shownBytes,
  int decodedBytes,
});

typedef SizeEntry = ({String group, String path, int bytes});
typedef HttpCall = ({
  String method,
  String url,
  int? status,
  double ms,

  /// Names of confidential values in the address, never the values.
  List<String> exposed,
});

List<String> exposedNames(Uri uri) => [
  if (uri.userInfo.isNotEmpty) 'user name and password',
  for (final name in uri.queryParametersAll.keys)
    if (RegExp(
      r'^(?:.*_)?(?:token|jwt|password|passwd|secret|session_?id|otp|cvv)$|token$',
      caseSensitive: false,
    ).hasMatch(name))
      name,
];

/// Time attributed to a function, averaged over the profiled visits.
typedef FunctionCost = ({String name, String url, double ms});

class CpuProfile {
  CpuProfile({
    required this.totalMs,
    required this.self,
    required this.app,
    required this.flame,
  });

  final double totalMs;

  /// Time spent in the function itself.
  final List<FunctionCost> self;

  /// Time of the sample's innermost *app* function, so framework and SDK work
  /// is charged to the code of yours that asked for it.
  final List<FunctionCost> app;
  final FlameNode flame;

  Map<String, dynamic> toJson() {
    List<Map<String, dynamic>> costs(List<FunctionCost> list) => [
      for (final f in list.take(40)) {'name': f.name, 'url': f.url, 'ms': f.ms},
    ];
    return {
      'totalMs': totalMs,
      'self': costs(self),
      'app': costs(app),
      // Slivers under 0.2% are invisible and only bloat the report.
      'flame': flame.toJson(minMs: totalMs * 0.002),
    };
  }
}

class FlameNode {
  FlameNode(this.name, {this.isApp = false});

  final String name;
  final bool isApp;
  double ms = 0;
  final Map<String, FlameNode> children = {};

  Map<String, dynamic> toJson({double minMs = 0}) => {
    'n': name,
    'v': double.parse(ms.toStringAsFixed(2)),
    if (isApp) 'a': 1,
    'c': [
      for (final child in children.values)
        if (child.ms >= minMs) child.toJson(minMs: minMs),
    ],
  };
}

typedef Allocation = ({String type, bool isApp, int bytes, int instances});

/// Instances that survived garbage collection after leaving every screen.
typedef Growth = ({String type, bool isApp, int instances, int bytes});

/// A list, map or set that got longer with the visits: `Cart._log`.
typedef Growing = ({String name, int before, int after});

/// Objects created at one line of code that were never disposed.
typedef Undisposed = ({String type, String url, int line, int count});

/// Why a leaked object is still reachable.
class Holder {
  const Holder({required this.path, this.callback, this.types = const {}});

  /// Readable chain ending at the leaked object: `Cart._listeners → ...`.
  final String path;

  /// Method registered as a callback somewhere, if one is on the chain.
  final String? callback;

  /// Classes on the chain, without the leaked one.
  final Set<String> types;
}

class MemoryProfile {
  MemoryProfile({
    required this.heapBytes,
    required this.externalBytes,
    required this.processBytes,
    required this.cycles,
    required this.allocations,
    required this.growth,
    this.holders = const {},
    this.growing = const [],
    this.undisposed = const [],
  });

  final int heapBytes;
  final int externalBytes;

  /// Whole process: Android's proportional set size, resident size elsewhere.
  final int processBytes;

  /// Visits to every screen between the two heap snapshots.
  final int cycles;
  final List<Allocation> allocations;
  final List<Growth> growth;

  /// By class name, for classes of the app that seem to leak.
  final Map<String, Holder> holders;
  final List<Growing> growing;

  /// Only debug builds know this.
  final List<Undisposed> undisposed;

  Map<String, dynamic> toJson() => {
    'heapBytes': heapBytes,
    'externalBytes': externalBytes,
    'processBytes': processBytes,
    'cycles': cycles,
    'allocations': [
      for (final a in allocations.take(40))
        {
          'type': a.type,
          'app': a.isApp,
          'bytes': a.bytes,
          'instances': a.instances,
        },
    ],
    'growing': [
      for (final g in growing)
        {'name': g.name, 'before': g.before, 'after': g.after},
    ],
    'undisposed': [
      for (final u in undisposed)
        {'type': u.type, 'url': u.url, 'line': u.line, 'count': u.count},
    ],
    'growth': [
      for (final g in growth.take(40))
        {
          'type': g.type,
          'app': g.isApp,
          'instances': g.instances,
          'bytes': g.bytes,
          'heldBy': holders[g.type]?.path,
        },
    ],
  };
}
