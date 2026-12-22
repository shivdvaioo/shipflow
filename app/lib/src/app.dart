import 'package:flutter/material.dart';

import 'cart_screen.dart';
import 'catalogue_screen.dart';
import 'product_screen.dart';
import 'shop.dart';

class ShopApp extends StatelessWidget {
  ShopApp({this.navigatorKey, Cart? cart, super.key}) : cart = cart ?? Cart();

  final GlobalKey<NavigatorState>? navigatorKey;
  final Cart cart;

  static Route<void> productRoute(Product product) =>
      MaterialPageRoute(builder: (_) => ProductScreen(product));

  static Route<void> cartRoute() =>
      MaterialPageRoute(builder: (_) => const CartScreen());

  @override
  Widget build(BuildContext context) => CartScope(
    cart: cart,
    child: MaterialApp(
      title: 'ShipFlow Shop',
      navigatorKey: navigatorKey,
      theme: ThemeData(colorSchemeSeed: const Color(0xFF1F5E4A)),
      darkTheme: ThemeData(
        colorSchemeSeed: const Color(0xFF1F5E4A),
        brightness: Brightness.dark,
      ),
      home: const CatalogueScreen(),
    ),
  );
}
