import 'package:shipflow_cli/src/profile/source.dart';
import 'package:test/test.dart';

/// A state class with [body], as the only file of an app.
AppSource state(String body) => AppSource({
  'lib/a.dart': 'import "x";\n\nclass _AState extends State<A> {\n$body\n}\n',
});

List<String> fixes(String body) => [
  for (final c in state(body).leakCauses('_AState')) c.fix,
];

void main() {
  test('points to a listener that is never removed', () {
    final cause = state("""
  void initState() {
    widget.cart.addListener(_onCart); // comment with a }
  }""").leakCauses('_AState').single;
    expect(cause.at.file, 'lib/a.dart');
    expect(cause.at.line, 5);
    expect(cause.at.code, startsWith('widget.cart.addListener(_onCart);'));
    expect(cause.callback, '_onCart');
    expect(
      cause.fix,
      'Add `widget.cart.removeListener(_onCart);` to dispose().',
    );
  });

  test('finds streams, timers, observers and controllers', () {
    expect(
      fixes("""
  final _text = TextEditingController();
  final _events = StreamController<int>.broadcast();
  void initState() {
    _sub = bloc.stream.listen(print);
    other.stream.listen(print);
    _timer = Timer.periodic(second, (_) {});
    WidgetsBinding.instance.addObserver(this);
  }"""),
      [
        contains('_text.dispose()'),
        contains('_events.close()'),
        contains('_sub.cancel()'),
        contains('Keep the result in a field'),
        contains('_timer.cancel()'),
        contains('removeObserver(this)'),
      ],
    );
  });

  test('accepts code that cleans up', () {
    expect(
      fixes("""
  late final _spin = AnimationController(vsync: this);
  void initState() {
    _spin.addListener(() => setState(() {}));
    cart.addListener(_onCart);
    _sub = stream.listen(print);
  }
  void dispose() {
    cart.removeListener(_onCart);
    _sub?.cancel();
    _spin.dispose();
  }"""),
      isEmpty,
    );
  });

  test('finds declarations of classes and functions, not calls', () {
    const source = AppSource({
      'lib/src/price.dart':
          'final a = cheapest(1);\n'
          'String cheapest(int seed) {\n  return "";\n}\n'
          'class Price {}\n',
    });
    expect(source.classNamed('Price')?.line, 5);
    expect(
      source.functionNamed('cheapest', 'package:shop/src/price.dart')?.line,
      2,
    );
    expect(source.classNamed('Missing'), isNull);
  });
}
