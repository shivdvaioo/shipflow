import 'package:flutter/material.dart';

import 'catalogue_screen.dart';
import 'shop.dart';

class ProductScreen extends StatelessWidget {
  const ProductScreen(this.product, {super.key});

  final Product product;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final related = catalogue
        .where((p) => p.category == product.category && p.id != product.id)
        .take(10)
        .toList();
    return Scaffold(
      appBar: AppBar(actions: const [CartButton()]),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            height: 280,
            decoration: BoxDecoration(
              color: product.color,
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          const SizedBox(height: 16),
          Text(product.name, style: text.headlineSmall),
          Text(
            '${product.category} · ${formatPrice(product.cents)}',
            style: text.bodyLarge,
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () => CartScope.read(context).add(product),
            child: const Text('Add to cart'),
          ),
          const SizedBox(height: 24),
          Text('More for ${product.category}', style: text.titleMedium),
          const SizedBox(height: 8),
          SizedBox(
            height: 220,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: related.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (_, i) =>
                  SizedBox(width: 160, child: ProductTile(related[i])),
            ),
          ),
        ],
      ),
    );
  }
}
