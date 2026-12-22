import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:shipflow_bench/shipflow_bench.dart';
import 'package:shipflow_demo/src/app.dart';
import 'package:shipflow_demo/src/flaws.dart';
import 'package:shipflow_demo/src/shop.dart';

/// Milliseconds of blocking work before the first frame. The gate's self-test
/// sets it to prove that a startup regression turns the build red.
const _startupDelay = int.fromEnvironment('SHIPFLOW_STARTUP_DELAY_MS');

/// Adds a screen with known problems, to prove that the profiler finds them.
const _withFlaws = bool.fromEnvironment('SHIPFLOW_FLAWS');

void main() {
  final navigator = GlobalKey<NavigatorState>();
  final cart = Cart();
  catalogue.take(12).forEach(cart.add);

  void push(Route<void> route) => navigator.currentState!.push(route);
  void pop() => navigator.currentState!.pop();

  final home = Completer<void>();

  runShipflowBench(
    ready: _withFlaws ? () => home.future : null,
    start: () {
      if (_startupDelay > 0) {
        sleep(const Duration(milliseconds: _startupDelay));
      }
      final shop = ShopApp(navigatorKey: navigator, cart: cart);
      if (!_withFlaws) return runApp(shop);
      // Like apps that show their own splash screen while they load.
      runApp(const ColoredBox(color: Colors.teal));
      Timer(const Duration(milliseconds: 500), () {
        runApp(shop);
        home.complete();
      });
    },
    screens: [
      BenchScreen(
        'product',
        open: () => push(ShopApp.productRoute(catalogue.first)),
        close: pop,
        use: () => _scroll(navigator),
      ),
      BenchScreen(
        'cart',
        open: () => push(ShopApp.cartRoute()),
        close: pop,
        use: () => _scroll(navigator),
      ),
      if (_withFlaws)
        BenchScreen(
          'flawed',
          open: () =>
              push(MaterialPageRoute(builder: (_) => FlawedScreen(cart: cart))),
          close: pop,
          use: () => Future.delayed(const Duration(seconds: 1)),
        ),
    ],
  );
}

/// Scrolls the visible screen's main list to the end and back.
Future<void> _scroll(GlobalKey<NavigatorState> navigator) async {
  ScrollableState? list;
  void find(Element element) {
    // The top route is visited last, its outermost list first.
    if (element.widget is Scrollable) {
      list = (element as StatefulElement).state as ScrollableState;
    } else {
      element.visitChildren(find);
    }
  }

  navigator.currentContext!.visitChildElements(find);
  final position = list!.position;
  for (final target in [position.maxScrollExtent, 0.0]) {
    await position.animateTo(
      target,
      duration: const Duration(milliseconds: 600),
      curve: Curves.easeInOut,
    );
  }
}
