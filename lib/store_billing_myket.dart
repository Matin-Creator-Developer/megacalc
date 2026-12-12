import 'package:myket_iap/myket_iap.dart';
import 'package:myket_iap/util/iab_result.dart';
import 'package:myket_iap/util/purchase.dart';

class BmStoreBilling {
  static const String storeFlavor = 'myket';
  static const String rsaKey = String.fromEnvironment('STORE_RSA_KEY', defaultValue: '');
  static String lastError = '';

  static Future<bool> donate({required String sku}) async {
    lastError = '';
    final cleanKey = rsaKey.replaceAll(RegExp(r'\s+'), '');
    if (cleanKey.isEmpty) { lastError = 'کلید RSA خالی است!'; return false; }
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
    } catch (e) { lastError = 'خطای مایکت: $e'; }
    return false;
  }
}
