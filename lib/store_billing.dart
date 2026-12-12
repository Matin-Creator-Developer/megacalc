import 'dart:async';
import 'package:flutter_poolakey/flutter_poolakey.dart';
import 'package:myket_iap/myket_iap.dart';
import 'package:myket_iap/util/iab_result.dart';
import 'package:myket_iap/util/purchase.dart';

class BmStoreBilling {
  static const String storeFlavor = String.fromEnvironment('STORE_FLAVOR', defaultValue: 'bazaar');
  static const String rsaKey = String.fromEnvironment('STORE_RSA_KEY', defaultValue: '');
  static String lastError = '';
  static bool _connected = false;

  static Future<bool> donate({required String sku}) async {
    lastError = '';
    final cleanKey = rsaKey.replaceAll(RegExp(r'\s+'), '');
    if (cleanKey.isEmpty) {
      lastError = 'کلید RSA در بیلد خالی است!';
      return false;
    }

    if (storeFlavor == 'bazaar') {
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
        final token = purchaseInfo.purchaseToken;
        if (token.isNotEmpty) {
          try { await FlutterPoolakey.consume(token); } catch (_) {}
          return true;
        }
      } catch (e) {
        _connected = false; lastError = 'خطای بازار: $e';
      }
    } else if (storeFlavor == 'myket') {
      try {
        final IabResult? initRes = await MyketIAP.init(rsaKey: cleanKey, enableDebugLogging: false);
        if (initRes == null || !initRes.isSuccess()) { lastError = 'اتصال به مایکت برقرار نشد.'; return false; }
        
        final Map resultMap = await MyketIAP.launchPurchaseFlow(sku: sku);
        final IabResult? res = resultMap[MyketIAP.RESULT] as IabResult?;
        final Purchase? purchase = resultMap[MyketIAP.PURCHASE] as Purchase?;
        
        if (res != null && res.isSuccess() && purchase != null) {
          try { await MyketIAP.consume(purchase: purchase); await MyketIAP.dispose(); } catch (_) {}
          return true;
        }
        try { await MyketIAP.dispose(); } catch (_) {}
      } catch (e) {
        lastError = 'خطای مایکت: $e';
      }
    }
    return false;
  }
}
