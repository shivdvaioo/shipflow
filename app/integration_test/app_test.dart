import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shipflow_demo/src/app.dart';
import 'package:shipflow_demo/src/shop.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a shopper adds a product and sees it in the cart', (
    tester,
  ) async {
    await tester.pumpWidget(ShopApp());
    await tester.pumpAndSettle();

    final product = catalogue.first;
    await tester.tap(find.text(product.name).first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Add to cart'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Cart').last);
    await tester.pumpAndSettle();

    expect(find.text('1 × ${formatPrice(product.cents)}'), findsOneWidget);
    expect(find.text('Total ${formatPrice(product.cents)}'), findsOneWidget);
  });
}
