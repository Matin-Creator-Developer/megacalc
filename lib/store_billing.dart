import 'dart:async';
import 'package:flutter_poolakey/flutter_poolakey.dart';

class BmStoreBilling {
  static const String storeFlavor = 'bazaar';
  static const String rsaKey = String.fromEnvironment('STORE_RSA_KEY', defaultValue: '');
  static String lastError = '';
  static bool _connected = false;

  static Future<bool> donate({required String sku}) async {
    lastError = '';
    final cleanKey = rsaKey.replaceAll(RegExp(r'\s+'), '');
    if (cleanKey.isEmpty) { lastError = 'کلید RSA خالی است!'; return false; }
    try {
      if (!_connected) {
        final completer = Completer<bool>();
        await FlutterPoolakey.connect(
          cleanKey,
          onSucceed: () { _connected = true; if (!completer.isCompleted) completer.complete(true); },
          onFailed: () { _connected = false; if (!completer.isCompleted) completer.complete(false); },
          onDisconnected: () { _connected = false; },
        );
        final ok = await completer.future.timeout(const Duration(seconds: 10), onTimeout: () => false);
        if (!ok) { lastError = 'اتصال به بازار برقرار نشد.'; return false; }
      }
      final purchaseInfo = await FlutterPoolakey.purchase(sku);
      if (purchaseInfo.purchaseToken.isNotEmpty) {
        try { await FlutterPoolakey.consume(purchaseInfo.purchaseToken); } catch (_) {}
        return true;
      }
    } catch (e) { _connected = false; lastError = 'خطای بازار: $e'; }
    return false;
  }
}
