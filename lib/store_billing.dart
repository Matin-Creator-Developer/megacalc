import 'package:iran_iap/iran_iap.dart';

class BmStoreBilling {
  static const String storeFlavor = String.fromEnvironment('STORE_FLAVOR', defaultValue: 'bazaar');
  static const String rsaKey = String.fromEnvironment('STORE_RSA_KEY', defaultValue: '');
  static String lastError = '';
  static bool _initialized = false;

  static Future<bool> _init() async {
    if (_initialized) return true;
    try {
      final provider = storeFlavor == 'bazaar' ? IapProvider.bazaar : IapProvider.myket;
      await IranIap.instance.init(
        provider: provider,
        rsaKey: rsaKey.replaceAll(RegExp(r'\s+'), ''),
      );
      _initialized = true;
      return true;
    } catch (e) {
      lastError = 'خطا در اتصال به فروشگاه: \$e';
      return false;
    }
  }

  static Future<bool> donate({required String sku}) async {
    lastError = '';
    if (!await _init()) return false;

    try {
      final result = await IranIap.instance.purchase(sku: sku);
      if (result.success) {
        return true;
      } else {
        lastError = result.errorMessage ?? 'پرداخت ناموفق بود.';
        return false;
      }
    } catch (e) {
      lastError = 'خطای پرداخت: \$e';
      return false;
    }
  }
}
