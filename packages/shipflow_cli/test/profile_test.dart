import 'package:shipflow_cli/src/profile/analyze.dart';
import 'package:shipflow_cli/src/profile/app_size.dart';
import 'package:shipflow_cli/src/profile/findings.dart';
import 'package:shipflow_cli/src/profile/model.dart';
import 'package:shipflow_cli/src/profile/report.dart';
import 'package:shipflow_cli/src/profile/source.dart';
import 'package:shipflow_cli/src/profile/target.dart';
import 'package:test/test.dart';
import 'package:vm_service/vm_service.dart' hide Frame;

const app = {'shop'};

ProfileFunction function(String name, String url, {String? type}) =>
    ProfileFunction(
      kind: 'Dart',
      inclusiveTicks: 0,
      exclusiveTicks: 0,
      resolvedUrl: url,
      function: FuncRef(
        id: name,
        name: name,
        owner: type == null ? null : ClassRef(id: type, name: type),
      ),
    );

ClassHeapStats heap(String type, String library, {required int count}) =>
    ClassHeapStats(
      classRef: ClassRef(
        id: type,
        name: type,
        library: LibraryRef(id: library, name: '', uri: library),
      ),
      accumulatedSize: count * 10,
      bytesCurrent: count * 10,
      instancesAccumulated: count,
      instancesCurrent: count,
    );

ScreenProfile screen({
  List<Frame> frames = const [],
  CpuProfile? cpu,
  List<Rebuild> rebuilds = const [],
  int tracedFrames = 0,
}) => ScreenProfile(
  name: 'cart',
  firstFrameMs: 40,
  frames: frames,
  cpu:
      cpu ?? CpuProfile(totalMs: 0, self: [], app: [], flame: FlameNode('all')),
  rebuilds: rebuilds,
  tracedFrames: tracedFrames,
);

Profile profile({
  ScreenProfile? cart,
  List<Growth> growth = const [],
  List<SizeEntry> size = const [],
  List<HttpCall> requests = const [],
  bool isEmulator = false,
  bool hasRealTimings = true,
}) => Profile(
  device: 'test',
  isEmulator: isEmulator,
  hasRealTimings: hasRealTimings,
  frameBudgetMs: 16.7,
  screens: [cart ?? screen()],
  memory: MemoryProfile(
    heapBytes: 1,
    externalBytes: 1,
    processBytes: 1,
    cycles: 5,
    allocations: [],
    growth: growth,
  ),
  size: size,
  requests: requests,
);

List<String> kinds(Profile p) => [for (final f in findProblems(p)) f.kind];

void main() {
  test('CPU time in the SDK is charged to the app function behind it', () {
    final cpu = analyzeCpu([
      CpuSamples(
        samplePeriod: 1000,
        functions: [
          function('sort', 'dart:core'),
          function('build', 'package:shop/cart.dart', type: 'Cart'),
          function('main', 'package:shop/main.dart'),
        ],
        samples: [
          CpuSample(stack: [0, 1, 2]),
          CpuSample(stack: [0, 1, 2]),
          CpuSample(stack: [2]),
        ],
      ),
    ], appPackages: app);
    expect(cpu.totalMs, 3);
    expect(cpu.self.first.name, 'sort');
    expect(cpu.app.first, (
      name: 'Cart.build',
      url: 'package:shop/cart.dart',
      ms: 2.0,
    ));
    expect(cpu.flame.children['main']!.children['Cart.build']!.ms, 2);
  });

  test('recognizes app code by the file path of compiled builds', () {
    String resolve(String url) => packageUrl(
      url,
      appPackages: app,
      libraries: {'package:shop/src/cart.dart'},
    );
    expect(
      resolve('file:///home/ci/lib/shop/lib/src/cart.dart'),
      'package:shop/src/cart.dart',
    );
    expect(resolve('file:///home/ci/other/lib/x.dart'), 'x.dart');
    expect(resolve('dart:core'), 'dart:core');
  });

  test('counts builds and the frames they happen in', () {
    Map<String, dynamic> e(int ts, String ph, String name) => {
      'ts': ts,
      'ph': ph,
      'name': name,
      'tid': 1,
    };
    final result = analyzeRebuilds(
      [
        e(5, 'B', 'BUILD'), e(6, 'B', 'Row'), e(7, 'E', ''), e(8, 'E', ''), //
        e(11, 'B', 'BUILD'), e(12, 'B', 'Row'), e(13, 'B', 'Text'),
        e(14, 'E', ''), e(15, 'E', ''), e(16, 'B', 'Row'), e(17, 'E', ''),
        e(18, 'E', ''), e(21, 'B', 'BUILD'), e(22, 'B', 'Row'),
        e(23, 'E', ''), e(24, 'E', ''), e(25, 'B', 'PAINT'), e(26, 'E', ''),
      ],
      (from: 10, to: 100),
      frameStarts: [4, 10, 20, 200],
      appClasses: {'Row'},
    );
    expect(result.frames, 2);
    expect(result.rebuilds, [
      (widget: 'Row', isApp: true, builds: 3, frames: 2),
      (widget: 'Text', isApp: false, builds: 1, frames: 1),
    ]);
  });

  test('adds up garbage collection in both event styles', () {
    final events = [
      {'name': 'CollectNewGeneration', 'ph': 'X', 'ts': 10, 'dur': 2000},
      {'name': 'CollectOldGeneration', 'ph': 'B', 'ts': 20, 'tid': 1},
      {'name': 'Mark', 'ph': 'X', 'ts': 21, 'dur': 500},
      {'name': 'CollectOldGeneration', 'ph': 'E', 'ts': 1020, 'tid': 1},
      {'name': 'CollectNewGeneration', 'ph': 'X', 'ts': 9000, 'dur': 2000},
    ];
    expect(analyzeGc(events, (from: 0, to: 5000)), 3);
  });

  test('growth lists only classes with more instances', () {
    AllocationProfile heapOf(int state) => AllocationProfile(
      members: [
        heap('CartState', 'package:shop/cart.dart', count: state),
        heap('String', 'dart:core', count: 9),
      ],
    );
    final growth = analyzeGrowth(heapOf(1), heapOf(6), appPackages: app);
    expect(growth.single, (
      type: 'CartState',
      isApp: true,
      instances: 5,
      bytes: 50,
    ));
  });

  test('parses both meminfo layouts', () {
    expect(parsePss('  TOTAL PSS:   2048   TOTAL RSS: 1'), 2048 * 1024);
    expect(parsePss('        TOTAL    1024     10'), 1024 * 1024);
    expect(parsePss('No process found'), 0);
  });

  test('groups APK files', () {
    expect(sizeGroup('lib/x86_64/libapp.so'), 'Dart code');
    expect(sizeGroup('assets/flutter_assets/a.png'), 'Assets');
    expect(sizeGroup('classes2.dex'), 'Java and Kotlin');
    expect(sizeGroup('resources.arsc'), 'Platform resources');
  });

  test('groups files of an iOS app', () {
    expect(iosSizeGroup('Frameworks/App.framework/App'), 'Dart code');
    expect(
      iosSizeGroup('Frameworks/App.framework/flutter_assets/a.png'),
      'Assets',
    );
    expect(
      iosSizeGroup('Frameworks/Flutter.framework/Flutter'),
      'Flutter engine',
    );
    expect(iosSizeGroup('Runner'), 'Other native code');
    expect(iosSizeGroup('Assets.car'), 'Platform resources');
  });

  test('reads events from flutter run --machine', () {
    expect(
      parseDaemonEvent('[{"event":"app.debugPort","params":{}}]')?['event'],
      'app.debugPort',
    );
    expect(parseDaemonEvent('Running pod install...'), isNull);
    expect(parseDaemonEvent('[{broken'), isNull);
  });

  group('findings', () {
    test('a clean profile has none', () => expect(kinds(profile()), isEmpty));

    test('jank, and raster jank only on real devices', () {
      final cart = screen(
        frames: [
          for (var i = 0; i < 10; i++)
            (buildMs: i < 3 ? 40.0 : 4.0, rasterMs: i < 3 ? 30.0 : 4.0),
        ],
      );
      expect(kinds(profile(cart: cart)), ['jank', 'raster_jank']);
      expect(kinds(profile(cart: cart, isEmulator: true)), ['jank']);
      expect(kinds(profile(cart: cart, hasRealTimings: false)), isEmpty);
    });

    test('expensive app functions', () {
      CpuProfile cpu(double ms) => CpuProfile(
        totalMs: 200,
        self: [],
        app: [(name: 'Cart.build', url: 'package:shop/cart.dart', ms: ms)],
        flame: FlameNode('all'),
      );
      expect(kinds(profile(cart: screen(cpu: cpu(80)))), ['cpu']);
      expect(kinds(profile(cart: screen(cpu: cpu(5)))), isEmpty);
    });

    test('widgets that rebuild in most frames, but only yours', () {
      final cart = screen(
        tracedFrames: 40,
        rebuilds: [
          (widget: 'Row', isApp: false, builds: 400, frames: 40),
          (widget: 'Tile', isApp: true, builds: 400, frames: 38),
          (widget: 'Header', isApp: true, builds: 3, frames: 3),
        ],
      );
      expect(
        findProblems(profile(cart: cart)).single.title,
        startsWith('Tile'),
      );
    });

    test('widgets that rebuild together are one finding', () {
      final cart = screen(
        tracedFrames: 20,
        rebuilds: [
          (widget: 'Button', isApp: true, builds: 1021, frames: 20),
          (widget: 'Marker', isApp: true, builds: 1020, frames: 20),
          (widget: 'Section', isApp: true, builds: 160, frames: 20),
        ],
      );
      final found = findProblems(profile(cart: cart));
      expect(found, hasLength(2));
      expect(found.first.evidence, contains('together with Marker'));
      expect(withoutIgnored(found, ['rebuild:Marker']), hasLength(1));
    });

    test('smaller assets are one finding', () {
      SizeEntry asset(String name, int kb) =>
          (group: 'Assets', path: name, bytes: kb * 1024);
      final found = findProblems(
        profile(size: [asset('a', 400), asset('font', 4000), asset('b', 500)]),
      );
      expect(found.map((f) => f.title), [
        'Large asset font',
        '2 assets between 300 KB and 1 MB',
      ]);
    });

    test('can be ignored by kind and title', () {
      final leaks = findProblems(
        profile(
          growth: [
            (type: 'ImageCache', isApp: true, instances: 5, bytes: 1),
            (type: 'CartState', isApp: true, instances: 5, bytes: 1),
          ],
        ),
      );
      expect(
        withoutIgnored(leaks, ['leak:ImageCache']).single.title,
        startsWith('CartState'),
      );
      expect(withoutIgnored(leaks, ['leak']), isEmpty);
      expect(withoutIgnored(leaks, ['jank']), hasLength(2));
    });

    test('leaks say what holds the object, and group what it holds', () {
      Growth grown(String type) =>
          (type: type, isApp: true, instances: 5, bytes: 1);
      InstanceRef instance(String type, {String kind = 'PlainInstance'}) =>
          InstanceRef(
            id: type,
            kind: kind,
            identityHashCode: 0,
            classRef: ClassRef(id: type, name: type),
          );
      final state = describeHolder(
        RetainingPath(
          elements: [
            RetainingObject(value: instance('_CartState')),
            RetainingObject(
              value: instance('_Closure', kind: 'Closure')
                ..closureFunction = FuncRef(
                  id: 'f',
                  name: '_onCart',
                  owner: FuncRef(
                    id: 'm',
                    name: '_onCart',
                    owner: ClassRef(id: 'c', name: '_CartState'),
                  ),
                ),
            ),
            RetainingObject(value: instance('_List', kind: 'List')),
            RetainingObject(
              value: instance('Cart'),
              parentField: '_listeners@25329750',
            ),
          ],
        ),
      );
      expect(state.path, 'Cart._listeners → _CartState._onCart()');
      expect(state.callback, '_onCart');

      final finding = findProblems(
        Profile(
          device: 'test',
          isEmulator: false,
          hasRealTimings: true,
          frameBudgetMs: 16.7,
          screens: [screen()],
          memory: MemoryProfile(
            heapBytes: 1,
            externalBytes: 1,
            processBytes: 1,
            cycles: 5,
            allocations: [],
            growth: [grown('CartScreen'), grown('_CartState')],
            holders: {
              '_CartState': state,
              'CartScreen': const Holder(
                path: '_CartState._widget',
                types: {'_CartState', 'Cart'},
              ),
            },
          ),
          size: [],
          requests: [],
        ),
        source: const AppSource({
          'lib/cart.dart':
              'class _CartState {\n  f() => cart.addListener(_onCart);\n}',
        }),
      ).single;
      expect(finding.title, '_CartState is leaking');
      expect(finding.evidence, contains('It also keeps CartScreen.'));
      expect(finding.source?.line, 2);
      expect(
        finding.advice,
        'Add `cart.removeListener(_onCart);` to dispose().',
      );
    });

    test('growth without a cause in the code is not called a leak', () {
      final finding = findProblems(
        Profile(
          device: 'test',
          isEmulator: false,
          hasRealTimings: true,
          frameBudgetMs: 16.7,
          screens: [screen()],
          memory: MemoryProfile(
            heapBytes: 1,
            externalBytes: 1,
            processBytes: 1,
            cycles: 5,
            allocations: [],
            growth: [(type: 'Story', isApp: true, instances: 5, bytes: 1)],
          ),
          size: [],
          requests: [],
        ),
      ).single;
      expect(finding.title, 'Story may be leaking');
      expect(finding.severity, Severity.medium);
    });

    test('a second profile shows what changed', () {
      Map<String, dynamic> run(List<String> titles) => {
        'device': 'x',
        'screens': [
          {'name': 'cart'},
        ],
        'findings': [
          for (final t in titles) {'title': t},
        ],
      };
      final text = changesSince(run(['a', 'b']), run(['b', 'c']));
      expect(text, contains('Gone: a'));
      expect(text, contains('New: c'));
      expect(changesSince(run([])..['device'] = 'y', run([])), isNull);
    });

    test('leaks need one instance per visit', () {
      Growth grown(int n) =>
          (type: 'CartState', isApp: true, instances: n, bytes: 1);
      expect(kinds(profile(growth: [grown(5)])), ['leak']);
      expect(kinds(profile(growth: [grown(1)])), isEmpty);
    });

    test('large assets, slow and failing requests', () {
      expect(
        kinds(
          profile(
            size: [(group: 'Assets', path: 'assets/a.png', bytes: 400 * 1024)],
            requests: [
              (
                method: 'GET',
                url: 'https://x/a',
                status: 200,
                ms: 1500,
                exposed: [],
              ),
              (
                method: 'GET',
                url: 'https://x/b',
                status: 500,
                ms: 10,
                exposed: [],
              ),
            ],
          ),
        ),
        ['slow_request', 'failed_request', 'asset'],
      );
    });
  });

  test('sees unsafe requests of the running app', () {
    HttpCall call(String url) => (
      method: 'GET',
      url: url.split('?').first,
      status: 200,
      ms: 1,
      exposed: exposedNames(Uri.parse(url)),
    );
    expect(
      kinds(
        profile(
          requests: [
            call('http://api.shop.ph/a'),
            call('http://10.0.2.2:3000/a'),
            call('https://api.shop.ph/b?access_token=abc&page=2'),
          ],
        ),
      ),
      ['cleartext_request', 'secret_in_request'],
    );
    expect(exposedNames(Uri.parse('https://a:b@x.ph/?q=token')), [
      'user name and password',
    ]);
  });

  test('the report cannot be broken out of by app names', () {
    final html = reportHtml({'device': '</script><script>alert(1)'});
    expect(html, isNot(contains('</script><script>alert')));
  });
}
