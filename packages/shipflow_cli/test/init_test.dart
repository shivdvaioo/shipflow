import 'package:shipflow_cli/src/init.dart';
import 'package:test/test.dart';

void main() {
  test('finds flavors in Kotlin and Groovy build files', () {
    const kotlin = '''
android {
    productFlavors {
        create("dev") {
            applicationIdSuffix = ".dev"
        }
        create("prod") { dimension = "env" }
    }
    buildTypes { release { } }
}''';
    const groovy = '''
    productFlavors {
        staging {
            dimension "env"
            manifestPlaceholders = [name: "x"]
        }
        production {
        }
    }''';
    expect(findFlavors(kotlin), ['dev', 'prod']);
    expect(findFlavors(groovy), ['staging', 'production']);
    expect(findFlavors('android {}'), isEmpty);
  });

  test('finds routes without parameters', () {
    expect(
      findRoutes([
        "GoRoute(path: '/orders/:id'), GoRoute(path: '/orders')",
        "routes: {'/cart': (_) => Cart()}, static const routeName = '/help';",
        "Image.asset('/not/a/route')",
      ]),
      ['/cart', '/help', '/orders'],
    );
  });

  test('puts the workflow at the root of a monorepo', () {
    final files = scaffold(
      AppInfo(
        package: 'shop',
        folder: 'apps/shop',
        applicationId: 'com.example.shop',
        flavors: ['dev', 'prod'],
        flutterVersion: '3.44.7',
        routes: ['/cart'],
        defaultBranch: 'develop',
      ),
      ref: 'v1.0.0',
    );
    expect(files.keys, [
      'benchmark/main.dart',
      '../../.github/workflows/shipflow.yml',
    ]);
    expect(files.values.first, contains("import 'package:shop/main.dart'"));
    expect(files.values.first, contains('///   /cart'));
    expect(files.values.last, contains('working-directory: apps/shop'));
    expect(files.values.last, contains('default: develop'));
    expect(files.values.last, contains("'30 days ago'"));
    expect(files.values.last, contains('flavor: dev # or prod'));
    expect(files.values.last, contains('flutter-quality.yml@v1.0.0'));
  });
}
