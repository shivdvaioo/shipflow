import 'package:flutter/widgets.dart';

class Product {
  const Product(this.id, this.name, this.category, this.cents, this.color);

  final int id;
  final String name;
  final String category;
  final int cents;
  final Color color;
}

/// A generated catalogue, so the sample needs no backend or images.
final List<Product> catalogue = List.unmodifiable([
  for (var i = 0; i < 200; i++)
    Product(
      i,
      '${_styles[i % _styles.length]} ${_items[i % _items.length]}',
      _categories[i % _categories.length],
      900 + (i * 737) % 9000,
      HSLColor.fromAHSL(1, (i * 47) % 360, .45, .72).toColor(),
    ),
]);

const _styles = ['Linen', 'Oak', 'Ceramic', 'Wool', 'Brass', 'Cork', 'Glass'];
const _items = ['lamp', 'chair', 'vase', 'throw', 'tray', 'mirror'];
const _categories = ['Living', 'Kitchen', 'Bedroom', 'Office'];

String formatPrice(int cents) => '\$${(cents / 100).toStringAsFixed(2)}';

class Cart extends ChangeNotifier {
  final Map<Product, int> _lines = {};

  Iterable<MapEntry<Product, int>> get lines => _lines.entries;
  int get count => _lines.values.fold(0, (sum, n) => sum + n);
  int get totalCents =>
      _lines.entries.fold(0, (sum, line) => sum + line.key.cents * line.value);

  void add(Product product) {
    _lines.update(product, (n) => n + 1, ifAbsent: () => 1);
    notifyListeners();
  }

  void remove(Product product) {
    final left = (_lines[product] ?? 0) - 1;
    left > 0 ? _lines[product] = left : _lines.remove(product);
    notifyListeners();
  }
}

/// Provides the [Cart]; widgets using [CartScope.of] rebuild when it changes.
class CartScope extends InheritedNotifier<Cart> {
  const CartScope({required Cart cart, required super.child, super.key})
    : super(notifier: cart);

  static Cart of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CartScope>()!.notifier!;

  /// Access without subscribing, for callbacks.
  static Cart read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<CartScope>()!.notifier!;
}
