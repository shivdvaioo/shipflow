/// Everything `shipflow profile` learned about one build.
class Profile {
  Profile({
    required this.device,
    required this.isEmulator,
    required this.frameBudgetMs,
    required this.screens,
    required this.memory,
    required this.size,
    required this.requests,
  });

  final String device;
  final bool isEmulator;
  final double frameBudgetMs;

  /// Startup first, then every benchmark screen.
  final List<ScreenProfile> screens;
  final MemoryProfile memory;
  final List<SizeEntry> size;
  final List<HttpCall> requests;

  Map<String, dynamic> toJson() => {
    'schema': 1,
    'device': device,
    'isEmulator': isEmulator,
    'frameBudgetMs': frameBudgetMs,
    'screens': [for (final s in screens) s.toJson()],
    'memory': memory.toJson(),
    'size': [
      for (final e in size)
        {'group': e.group, 'path': e.path, 'bytes': e.bytes},
    ],
    'requests': [
      for (final r in requests)
        {'method': r.method, 'url': r.url, 'status': r.status, 'ms': r.ms},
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
  });

  final String name;
  final double firstFrameMs;
  final List<Frame> frames;
  final CpuProfile cpu;
  final List<Rebuild> rebuilds;

  /// Frames in the traced pass, the denominator for [Rebuild.frames].
  final int tracedFrames;

  /// Time spent in garbage collection during the traced visit.
  final double gcMs;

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
  };
}

typedef Frame = ({double buildMs, double rasterMs});

/// How often a widget class was built, and in how many distinct frames.
typedef Rebuild = ({String widget, bool isApp, int builds, int frames});

typedef SizeEntry = ({String group, String path, int bytes});
typedef HttpCall = ({String method, String url, int? status, double ms});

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

class MemoryProfile {
  MemoryProfile({
    required this.heapBytes,
    required this.externalBytes,
    required this.pssBytes,
    required this.cycles,
    required this.allocations,
    required this.growth,
  });

  final int heapBytes;
  final int externalBytes;

  /// Android's proportional set size for the whole process.
  final int pssBytes;

  /// Visits to every screen between the two heap snapshots.
  final int cycles;
  final List<Allocation> allocations;
  final List<Growth> growth;

  Map<String, dynamic> toJson() => {
    'heapBytes': heapBytes,
    'externalBytes': externalBytes,
    'pssBytes': pssBytes,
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
    'growth': [
      for (final g in growth.take(40))
        {
          'type': g.type,
          'app': g.isApp,
          'instances': g.instances,
          'bytes': g.bytes,
        },
    ],
  };
}
