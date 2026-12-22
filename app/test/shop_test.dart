import 'package:flutter_test/flutter_test.dart';
import 'package:shipflow_demo/src/app.dart';
import 'package:shipflow_demo/src/shop.dart';

void main() {
  test('cart counts, totals and removes lines', () {
    final cart = Cart();
    final product = catalogue.first;
    cart
      ..add(product)
      ..add(product);
    expect(cart.count, 2);
    expect(cart.totalCents, product.cents * 2);
    cart
      ..remove(product)
      ..remove(product)
      ..remove(product);
    expect(cart.lines, isEmpty);
  });

  testWidgets('an empty cart says so', (tester) async {
    await tester.pumpWidget(ShopApp());
    await tester.tap(find.byTooltip('Cart'));
    await tester.pumpAndSettle();
    expect(find.text('Your cart is empty'), findsOneWidget);
  });

  testWidgets('removing a line updates the total', (tester) async {
    final cart = Cart()
      ..add(catalogue[0])
      ..add(catalogue[1]);
    await tester.pumpWidget(ShopApp(cart: cart));
    await tester.tap(find.byTooltip('Cart'));
    await tester.pumpAndSettle();
    expect(find.text('Total ${formatPrice(cart.totalCents)}'), findsOneWidget);

    await tester.tap(find.byTooltip('Remove one ${catalogue[0].name}'));
    await tester.pumpAndSettle();
    expect(
      find.text('Total ${formatPrice(catalogue[1].cents)}'),
      findsOneWidget,
    );
  });
}
