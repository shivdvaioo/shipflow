import 'package:flutter/material.dart';

import 'shop.dart';

class CartScreen extends StatelessWidget {
  const CartScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final cart = CartScope.of(context);
    final lines = cart.lines.toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Cart')),
      body: lines.isEmpty
          ? const Center(child: Text('Your cart is empty'))
          : ListView.builder(
              itemCount: lines.length,
              itemBuilder: (_, i) {
                final MapEntry(key: product, value: quantity) = lines[i];
                return ListTile(
                  leading: CircleAvatar(backgroundColor: product.color),
                  title: Text(product.name),
                  subtitle: Text('$quantity × ${formatPrice(product.cents)}'),
                  trailing: IconButton(
                    tooltip: 'Remove one ${product.name}',
                    onPressed: () => cart.remove(product),
                    icon: const Icon(Icons.remove_circle_outline),
                  ),
                );
              },
            ),
      bottomNavigationBar: lines.isEmpty
          ? null
          : BottomAppBar(
              child: Text(
                'Total ${formatPrice(cart.totalCents)}',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
    );
  }
}
