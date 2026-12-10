import 'dart:math' as math;
import 'dart:convert'; // برای ذخیره تاریخچه
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MegaCalcApp());
}

class MegaCalcApp extends StatelessWidget {
  const MegaCalcApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ماشین‌حساب فضایی‌ها',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(useMaterial3: true),
      home: const Directionality(
        textDirection: TextDirection.rtl,
        child: CalculatorScreen(),
      ),
    );
  }
}

class _BigDecimal {
  final BigInt val;
  final int scale;
  const _BigDecimal(this.val, this.scale);

  double toDouble() {
    if (val == BigInt.zero) return 0.0;
    final s = _formatStatic(this);
    return double.tryParse(s) ?? double.infinity;
  }

  static _BigDecimal fromDouble(double d) {
    if (d.isNaN || d.isInfinite) throw Exception("MATH_ERR");
    if (d == 0.0) return _BigDecimal(BigInt.zero, 0);
    if (d.abs() < 1e-12) return _BigDecimal(BigInt.zero, 0);
    String s = d.toStringAsFixed(10);
    s = s.replaceFirst(RegExp(r'\.?0+$'), '');
    return _parseStatic(s);
  }

  static _BigDecimal _parseStatic(String str) {
    BigInt sign = BigInt.one;
    if (str.startsWith('-')) {
      sign = -BigInt.one;
      str = str.substring(1);
    } else if (str.startsWith('+')) {
      str = str.substring(1);
    }
    final parts = str.split('.');
    final intPart = parts[0].isEmpty ? "0" : parts[0];
    final fracPart = parts.length > 1 ? parts[1] : "";
    final scale = fracPart.length;
    var combined = (intPart + fracPart).replaceFirst(RegExp(r'^0+'), '');
    if (combined.isEmpty) combined = "0";
    return _BigDecimal(sign * BigInt.parse(combined), scale);
  }

  static String _formatStatic(_BigDecimal bd) {
    final isNeg = bd.val.isNegative;
    final v = isNeg ? -bd.val : bd.val;
    var s = v.toString();
    if (bd.scale > 0) {
      if (s.length <= bd.scale) {
        s = "0.${"0" * (bd.scale - s.length)}$s";
      } else {
        final cut = s.length - bd.scale;
        s = "${s.substring(0, cut)}.${s.substring(cut)}";
      }
      s = s.replaceFirst(RegExp(r'\.?0+$'), '');
    }
    return (isNeg && s != "0" ? "-" : "") + s;
  }
}

class _ScalePart {
  final int value;
  final String unit;
  final bool highTier;
  const _ScalePart(this.value, this.unit, this.highTier);
}

class _HistoryItem {
  final String expr;
  final String result;
  const _HistoryItem(this.expr, this.result);

  // اضافه شده برای ذخیره در SharedPreferences
  Map<String, dynamic> toJson() => {'expr': expr, 'result': result};
  factory _HistoryItem.fromJson(Map<String, dynamic> json) =>
      _HistoryItem(json['expr'], json['result']);
}

class _ExprParser {
  final String src;
  final bool isDeg;
  int pos = 0;

  _ExprParser(this.src, this.isDeg);

  _BigDecimal parse() {
    final res = _parseAddSub();
    return res;
  }

  String _peek() => pos < src.length ? src[pos] : '';

  bool _matchStr(String s) {
    if (src.startsWith(s, pos)) {
      pos += s.length;
      return true;
    }
    return false;
  }

  _BigDecimal _parseAddSub() {
    var left = _parseMulDiv();
    while (pos < src.length) {
      final ch = _peek();
      if (ch == '+') {
        pos++;
        left = _addBD(left, _parseMulDiv());
      } else if (ch == '-') {
        pos++;
        left = _subBD(left, _parseMulDiv());
      } else {
        break;
      }
    }
    return left;
  }

  _BigDecimal _parseMulDiv() {
    var left = _parseUnary();
    while (pos < src.length) {
      final ch = _peek();
      if (ch == '×' || ch == '*') {
        pos++;
        left = _mulBD(left, _parseUnary());
      } else if (ch == '÷' || ch == '/') {
        pos++;
        left = _divBD(left, _parseUnary());
      } else if (ch == '(' ||
          ch == 'π' ||
          ch == 'e' ||
          ch == '√' ||
          RegExp(r'[a-z]').hasMatch(ch)) {
        left = _mulBD(left, _parseUnary());
      } else {
        break;
      }
    }
    return left;
  }

  _BigDecimal _parseUnary() {
    if (_peek() == '+') {
      pos++;
      return _parseUnary();
    }
    if (_peek() == '-') {
      pos++;
      final v = _parseUnary();
      return _BigDecimal(-v.val, v.scale);
    }
    return _parsePower();
  }

  _BigDecimal _parsePower() {
    var base = _parsePostfix();
    if (_peek() == '^') {
      pos++;
      final exp = _parseUnary();
      return _powBD(base, exp);
    }
    return base;
  }

  _BigDecimal _parsePostfix() {
    var val = _parsePrimary();
    while (pos < src.length) {
      final ch = _peek();
      if (ch == '!') {
        pos++;
        val = _factBD(val);
      } else if (ch == '%') {
        pos++;
        val = _divBD(val, _BigDecimal(BigInt.from(100), 0));
      } else {
        break;
      }
    }
    return val;
  }

  _BigDecimal _parsePrimary() {
    if (_peek() == '(') {
      pos++;
      final val = _parseAddSub();
      if (_peek() == ')') pos++;
      return val;
    }
    if (_matchStr('π')) {
      return _BigDecimal._parseStatic('3.1415926535');
    }
    if (_matchStr('e')) {
      return _BigDecimal._parseStatic('2.7182818284');
    }
    if (_matchStr('√')) {
      final inner = _parsePrimary();
      return _sqrtBD(inner);
    }
    for (final fn in ['sin', 'cos', 'tan', 'log', 'ln']) {
      if (_matchStr(fn)) {
        final arg = _parsePrimary();
        return _applyFunc(fn, arg);
      }
    }

    final start = pos;
    while (pos < src.length && RegExp(r'[\d.]').hasMatch(src[pos])) {
      pos++;
    }
    if (start == pos) {
      return _BigDecimal(BigInt.zero, 0);
    }
    return _BigDecimal._parseStatic(src.substring(start, pos));
  }

  _BigDecimal _applyFunc(String fn, _BigDecimal arg) {
    final d = arg.toDouble();
    final rad = isDeg ? d * math.pi / 180.0 : d;
    double out;
    switch (fn) {
      case 'sin':
        out = math.sin(rad);
        break;
      case 'cos':
        out = math.cos(rad);
        break;
      case 'tan':
        if (isDeg && (d % 180 == 90 || d % 180 == -90)) {
          throw Exception("MATH_ERR");
        }
        out = math.tan(rad);
        break;
      case 'log':
        if (d <= 0) throw Exception("MATH_ERR");
        out = math.log(d) / math.ln10;
        break;
      case 'ln':
        if (d <= 0) throw Exception("MATH_ERR");
        out = math.log(d);
        break;
      default:
        out = d;
    }
    return _BigDecimal.fromDouble(out);
  }

  static _BigDecimal _normalize(_BigDecimal bd) {
    if (bd.val == BigInt.zero) return _BigDecimal(BigInt.zero, 0);
    var v = bd.val;
    var s = bd.scale;
    final ten = BigInt.from(10);
    while (s > 0 && v % ten == BigInt.zero) {
      v = v ~/ ten;
      s--;
    }
    return _BigDecimal(v, s);
  }

  static _BigDecimal _addBD(_BigDecimal a, _BigDecimal b) {
    final maxS = a.scale > b.scale ? a.scale : b.scale;
    final vA = a.val * BigInt.from(10).pow(maxS - a.scale);
    final vB = b.val * BigInt.from(10).pow(maxS - b.scale);
    return _normalize(_BigDecimal(vA + vB, maxS));
  }

  static _BigDecimal _subBD(_BigDecimal a, _BigDecimal b) {
    return _addBD(a, _BigDecimal(-b.val, b.scale));
  }

  static _BigDecimal _mulBD(_BigDecimal a, _BigDecimal b) {
    return _normalize(_BigDecimal(a.val * b.val, a.scale + b.scale));
  }

  static _BigDecimal _divBD(_BigDecimal a, _BigDecimal b) {
    if (b.val == BigInt.zero) throw Exception("DIV_ZERO");
    const extraPrecision = 10;
    final scaleDiff = (b.scale - a.scale) + extraPrecision;
    var num = a.val;
    var den = b.val;
    if (scaleDiff >= 0) {
      num = num * BigInt.from(10).pow(scaleDiff);
    } else {
      den = den * BigInt.from(10).pow(-scaleDiff);
    }
    return _normalize(_BigDecimal(num ~/ den, extraPrecision));
  }

  static _BigDecimal _powBD(_BigDecimal base, _BigDecimal exp) {
    final nExp = _normalize(exp);
    if (nExp.scale == 0 && !nExp.val.isNegative) {
      if (nExp.val > BigInt.from(5000)) {
        throw Exception("TOO_BIG");
      }
      final eInt = nExp.val.toInt();
      if (eInt == 0) return _BigDecimal(BigInt.one, 0);
      final nBase = _normalize(base);
      if (nBase.val.toString().length * eInt > 20000) {
        throw Exception("TOO_BIG");
      }
      return _normalize(_BigDecimal(nBase.val.pow(eInt), nBase.scale * eInt));
    }
    final res = math.pow(base.toDouble(), exp.toDouble()).toDouble();
    return _BigDecimal.fromDouble(res);
  }

  static _BigDecimal _factBD(_BigDecimal a) {
    final n = _normalize(a);
    if (n.scale != 0 || n.val.isNegative) {
      throw Exception("MATH_ERR");
    }
    if (n.val > BigInt.from(2000)) {
      throw Exception("TOO_BIG");
    }
    final limit = n.val.toInt();
    var res = BigInt.one;
    for (int i = 2; i <= limit; i++) {
      res *= BigInt.from(i);
    }
    return _BigDecimal(res, 0);
  }

  static _BigDecimal _sqrtBD(_BigDecimal a) {
    if (a.val.isNegative) throw Exception("MATH_ERR");
    if (a.val == BigInt.zero) return _BigDecimal(BigInt.zero, 0);
    const prec = 10;
    final shift = (2 * prec) - a.scale;
    BigInt scaled;
    if (shift >= 0) {
      scaled = a.val * BigInt.from(10).pow(shift);
    } else {
      scaled = a.val ~/ BigInt.from(10).pow(-shift);
    }
    if (scaled == BigInt.zero) return _BigDecimal(BigInt.zero, 0);
    final bitLen = scaled.bitLength;
    var x = BigInt.one << ((bitLen + 1) >> 1);
    while (true) {
      final y = (x + (scaled ~/ x)) >> 1;
      if (y >= x) break;
      x = y;
    }
    return _normalize(_BigDecimal(x, prec));
  }
}

class CalculatorScreen extends StatefulWidget {
  const CalculatorScreen({super.key});

  @override
  State<CalculatorScreen> createState() => _CalculatorScreenState();
}

class _CalculatorScreenState extends State<CalculatorScreen> {
  static const List<String> _scaleNames = [
    "",
    "هزار",
    "میلیون",
    "میلیارد",
    "تریلیون (هزار میلیارد / همت)",
    "کوادریلیون (میلیون میلیارد)",
    "کوینتیلیون (میلیارد میلیارد)",
    "سکستیلیون",
    "سپتیلیون",
    "اکتیلیون",
    "نونیلیون",
    "دسیلیون",
    "آندسیلیون",
    "دودسیلیون",
    "تریدسیلیون",
    "کواتوردسیلیون",
    "کویندسیلیون",
    "سکسدسیلیون",
    "سپتندسیلیون",
    "اکتودسیلیون",
    "نومدسیلیون",
    "ویجینتیلیون",
  ];

  String _rawExpression = "";
  String _lastCleanResult = "0";
  String _displayResult = "= 0";
  bool _isLight = false;
  bool _isScientific = false;
  bool _isDeg = true;
  String? _errorMsg;
  final List<_HistoryItem> _history = [];

  @override
  void initState() {
    super.initState();
    _loadTheme();
    _loadHistory(); // لود تاریخچه از حافظه
  }

  Future<void> _loadTheme() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString('megacalc_theme') ?? 'dark';
    if (mounted) {
      setState(() => _isLight = saved == 'light');
    }
  }

  Future<void> _toggleTheme() async {
    setState(() => _isLight = !_isLight);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('megacalc_theme', _isLight ? 'light' : 'dark');
  }

  // ====== توابع ذخیره و بازیابی تاریخچه ======
  Future<void> _loadHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final historyJson = prefs.getString('megacalc_history');
    if (historyJson != null) {
      try {
        final List<dynamic> decoded = jsonDecode(historyJson);
        if (mounted) {
          setState(() {
            _history.clear();
            _history.addAll(decoded.map((e) => _HistoryItem.fromJson(e)));
          });
        }
      } catch (e) {
        debugPrint('Error loading history: $e');
      }
    }
  }

  Future<void> _saveHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(_history.map((e) => e.toJson()).toList());
    await prefs.setString('megacalc_history', encoded);
  }
  // ==========================================

  Color get _bg => _isLight ? const Color(0xFFF1F5F9) : const Color(0xFF070A12);
  Color get _screenBg => _isLight ? Colors.white : const Color(0xFF0F1626);
  Color get _screenBorder => _isLight
      ? const Color(0xFF0D9488).withOpacity(0.35)
      : const Color(0xFF00F5D4).withOpacity(0.28);
  Color get _btnBg => _isLight ? Colors.white : const Color(0xFF162035);
  Color get _btnOpBg =>
      _isLight ? const Color(0xFFF3E8FF) : const Color(0xFF231942);
  Color get _btnSciBg =>
      _isLight ? const Color(0xFFE0F2FE) : const Color(0xFF132238);
  Color get _neonCyan =>
      _isLight ? const Color(0xFF0D9488) : const Color(0xFF00F5D4);
  Color get _neonPurple =>
      _isLight ? const Color(0xFF7E22CE) : const Color(0xFF9B5DE5);
  Color get _neonOrange =>
      _isLight ? const Color(0xFFEA580C) : const Color(0xFFF97316);
  Color get _neonGold =>
      _isLight ? const Color(0xFFD97706) : const Color(0xFFFBBF24);
  Color get _textColor =>
      _isLight ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC);
  Color get _mutedColor =>
      _isLight ? const Color(0xFF64748B) : const Color(0xFF94A3B8);
  Color get _wordsBg => _isLight
      ? const Color(0xFF7E22CE).withOpacity(0.07)
      : const Color(0xFF9B5DE5).withOpacity(0.12);
  Color get _wordsBorder => _isLight
      ? const Color(0xFF7E22CE).withOpacity(0.30)
      : const Color(0xFF9B5DE5).withOpacity(0.40);
  Color get _modalBg => _isLight ? Colors.white : const Color(0xFF111827);

  String _addCommas(String intStr) {
    String sign = "";
    if (intStr.startsWith("-")) {
      sign = "-";
      intStr = intStr.substring(1);
    }
    final formatted = intStr.replaceAllMapped(
      RegExp(r'\B(?=(\d{3})+(?!\d))'),
      (m) => ',',
    );
    return sign + formatted;
  }

  String _formatNumberString(String numStr) {
    final parts = numStr.split('.');
    return _addCommas(parts[0]) + (parts.length > 1 ? '.${parts[1]}' : '');
  }

  String _formatExpression(String expr) {
    if (expr.isEmpty) return "0";
    return expr.replaceAllMapped(RegExp(r'\d+(\.\d+)?'), (m) {
      return _formatNumberString(m.group(0)!);
    });
  }

  String _evaluateExact(String expr) {
    var clean = expr;
    while (true) {
      final next = clean.replaceFirst(
        RegExp(r'(sin|cos|tan|log|ln|√)?[×÷+\-^.(]+$'),
        '',
      );
      if (next == clean) break;
      clean = next;
    }
    if (clean.isEmpty) return "0";
    final openCount = '('.allMatches(clean).length;
    final closeCount = ')'.allMatches(clean).length;
    if (openCount > closeCount) {
      clean += ')' * (openCount - closeCount);
    }
    final parser = _ExprParser(clean, _isDeg);
    final res = parser.parse();
    return _BigDecimal._formatStatic(res);
  }

  void _recalculate() {
    try {
      final exact = _evaluateExact(_rawExpression);
      final formatted = _formatNumberString(exact);
      setState(() {
        _errorMsg = null;
        _lastCleanResult = exact;
        _displayResult = "= $formatted";
      });
    } catch (e) {
      final msg = e.toString();
      String err = "⛔ خطای محاسبه!";
      if (msg.contains("DIV_ZERO")) {
        err = "⛔ تقسیم بر صفر!";
      } else if (msg.contains("TOO_BIG")) {
        err = "🌌 عدد بیش از حد فضایی شد!";
      }
      setState(() {
        _errorMsg = err;
        _displayResult = err;
      });
    }
  }

  void _appendText(String t) {
    _rawExpression += t;
    _recalculate();
  }

  void _appendOp(String op) {
    if (_rawExpression.isEmpty) {
      if (op == '-') {
        _rawExpression = '-';
        _recalculate();
      }
      return;
    }
    if ("×÷+-^".contains(_rawExpression[_rawExpression.length - 1])) {
      _rawExpression =
          _rawExpression.substring(0, _rawExpression.length - 1) + op;
    } else {
      _rawExpression += op;
    }
    _recalculate();
  }

  void _appendDot() {
    final parts = _rawExpression.split(RegExp(r'[×÷+\-^()]'));
    final current = parts.isNotEmpty ? parts.last : "";
    if (!current.contains('.')) {
      _rawExpression += current.isEmpty ? "0." : ".";
      _recalculate();
    }
  }

  void _backspace() {
    if (_rawExpression.isEmpty) return;
    for (final fn in ['sin(', 'cos(', 'tan(', 'log(', 'ln(', '√(']) {
      if (_rawExpression.endsWith(fn)) {
        _rawExpression =
            _rawExpression.substring(0, _rawExpression.length - fn.length);
        _recalculate();
        return;
      }
    }
    _rawExpression = _rawExpression.substring(0, _rawExpression.length - 1);
    _recalculate();
  }

  void _clearAll() {
    setState(() {
      _rawExpression = "";
      _lastCleanResult = "0";
      _displayResult = "= 0";
      _errorMsg = null;
    });
  }

  void _lockResult() {
    if (_errorMsg == null &&
        _rawExpression.isNotEmpty &&
        _lastCleanResult.isNotEmpty) {
      if (_rawExpression != _lastCleanResult) {
        setState(() {
          _history.insert(0, _HistoryItem(_rawExpression, _lastCleanResult));
          if (_history.length > 30) _history.removeLast();
        });
        _saveHistory(); // ذخیره در حافظه به محض محاسبه جدید
      }
      _rawExpression = _lastCleanResult;
      _recalculate();
    }
  }

  Future<void> _copyExactResult() async {
    final formatted = _formatNumberString(_lastCleanResult);
    await Clipboard.setData(ClipboardData(text: formatted));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '✅ عدد کامل کپی شد:\n$formatted',
          textDirection: TextDirection.rtl,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _openHistoryModal() {
    showModalBottomSheet(
      context: context,
      backgroundColor: _modalBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '🕒 تاریخچه محاسبات',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        color: _neonCyan,
                      ),
                    ),
                    if (_history.isNotEmpty)
                      TextButton(
                        onPressed: () {
                          setState(() => _history.clear());
                          _saveHistory(); // ذخیره پاکسازی در حافظه
                          Navigator.pop(ctx);
                        },
                        child: const Text(
                          'پاکسازی',
                          style: TextStyle(color: Color(0xFFEF4444)),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                if (_history.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 28),
                    child: Text(
                      'هنوز محاسبه‌ای ثبت نشده! بعد از هر محاسبه دکمه = رو بزن.',
                      style: TextStyle(color: _mutedColor, fontSize: 13),
                    ),
                  )
                else
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 320),
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: _history.length,
                      separatorBuilder: (_, __) =>
                          Divider(color: _mutedColor.withOpacity(0.2)),
                      itemBuilder: (_, i) {
                        final item = _history[i];
                        return ListTile(
                          dense: true,
                          onTap: () {
                            _rawExpression = item.result;
                            _recalculate();
                            Navigator.pop(ctx);
                          },
                          title: Directionality(
                            textDirection: TextDirection.ltr,
                            child: Text(
                              _formatExpression(item.expr),
                              textAlign: TextAlign.right,
                              style:
                                  TextStyle(color: _mutedColor, fontSize: 13),
                            ),
                          ),
                          subtitle: Directionality(
                            textDirection: TextDirection.ltr,
                            child: Text(
                              "= ${_formatNumberString(item.result)}",
                              textAlign: TextAlign.right,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: _neonCyan,
                                fontWeight: FontWeight.w900,
                                fontSize: 15,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openStore(String store) async {
    const pkg = "ir.matinmohammadi.bodymod";
    final url = store == "bazaar"
        ? "https://cafebazaar.ir/app/$pkg"
        : "https://myket.ir/app/$pkg";
    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }

  void _openOtherAppsModal() {
    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: Dialog(
          backgroundColor: _modalBg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
            side: BorderSide(color: _neonPurple, width: 2),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('🚀', style: TextStyle(fontSize: 34)),
                const SizedBox(height: 6),
                Text(
                  'سایر برنامه‌های کاربردی ما',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    color: _neonCyan,
                  ),
                ),
                const SizedBox(height: 8),
                RichText(
                  textAlign: TextAlign.center,
                  text: TextSpan(
                    style: TextStyle(
                      fontSize: 13,
                      color: _mutedColor,
                      height: 1.65,
                    ),
                    children: [
                      const TextSpan(
                        text: 'سایر برنامه‌ها (مثل هوش مصنوعی تناسب اندام ',
                      ),
                      TextSpan(
                        text: 'BodyMod',
                        style: TextStyle(
                          fontWeight: FontWeight.w900,
                          color: _textColor,
                        ),
                      ),
                      const TextSpan(
                        text: ') رو می‌خوای از کدوم مارکت نصب کنی؟',
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF059669),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    onPressed: () => _openStore('bazaar'),
                    child: const Text(
                      '🛒 مشاهده و نصب از کافه‌بازار',
                      style: TextStyle(fontWeight: FontWeight.w900),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF2563EB),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    onPressed: () => _openStore('myket'),
                    child: const Text(
                      '🟦 مشاهده و نصب از مایکت',
                      style: TextStyle(fontWeight: FontWeight.w900),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: Text(
                    'بستن پنجره ✕',
                    style: TextStyle(
                      color: _mutedColor,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ====== دکمه و پنجره تبدیل‌ها ======
  void _openConversionsModal() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: _modalBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => _ConversionsWidget(
        modalBg: _modalBg,
        neonCyan: _neonCyan,
        textColor: _textColor,
        mutedColor: _mutedColor,
        isLight: _isLight,
      ),
    );
  }
  // ====================================

  Widget _buildWordsBreakdown() {
    if (_errorMsg != null) {
      return Text(
        _errorMsg!,
        style: TextStyle(color: _textColor, fontSize: 13.5, height: 1.7),
      );
    }
    if (_rawExpression.isEmpty) {
      return Text(
        '👽 اعداد نجومی رو وارد کن! هر چقدر هم بزرگ بشه، بدون e+ تمام رقم‌هاش رو می‌نویسم و از میلیارد تا ویجینتیلیون برات معنی می‌کنم!',
        style: TextStyle(color: _textColor, fontSize: 13, height: 1.7),
      );
    }

    var numStr = _lastCleanResult;
    if (numStr.isEmpty || numStr == "0") {
      return Text(
        '۰ (صفر)',
        style: TextStyle(color: _textColor, fontSize: 13.5),
      );
    }

    bool isNeg = false;
    if (numStr.startsWith('-')) {
      isNeg = true;
      numStr = numStr.substring(1);
    }

    final parts = numStr.split('.');
    final intStr = parts[0].isEmpty ? "0" : parts[0];
    final fracStr = parts.length > 1 ? parts[1] : "";

    final groups = <String>[];
    for (int i = intStr.length; i > 0; i -= 3) {
      final start = (i - 3) < 0 ? 0 : (i - 3);
      groups.add(intStr.substring(start, i));
    }

    final scaleParts = <_ScalePart>[];
    for (int idx = groups.length - 1; idx >= 0; idx--) {
      final val = int.tryParse(groups[idx]) ?? 0;
      if (val == 0) continue;
      final unit = idx < _scaleNames.length
          ? _scaleNames[idx]
          : '(۱۰ به توان ${idx * 3})';
      scaleParts.add(_ScalePart(val, unit, idx >= 3));
    }

    final totalDigits = intStr.length;
    final widgets = <Widget>[];

    if (isNeg) {
      widgets.add(Text(
        'منفی ',
        style: TextStyle(
          color: _textColor,
          fontWeight: FontWeight.w800,
          fontSize: 13,
        ),
      ));
    }

    if (scaleParts.isEmpty) {
      widgets.add(Text('۰', style: TextStyle(color: _textColor)));
    } else {
      for (int i = 0; i < scaleParts.length; i++) {
        final sp = scaleParts[i];
        final badgeColor = sp.highTier ? _neonGold : _neonCyan;
        widgets.add(
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: badgeColor.withOpacity(0.14),
              border: Border.all(color: badgeColor),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              sp.unit.isEmpty ? '${sp.value}' : '${sp.value} ${sp.unit}',
              style: TextStyle(
                color: badgeColor,
                fontWeight: FontWeight.w900,
                fontSize: 12.5,
              ),
            ),
          ),
        );
        if (i < scaleParts.length - 1) {
          widgets.add(
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: Text(
                'و',
                style: TextStyle(color: _textColor, fontSize: 13),
              ),
            ),
          );
        }
      }
    }

    if (fracStr.isNotEmpty) {
      final fracClean = fracStr.replaceFirst(RegExp(r'^0+'), '');
      final fLen = fracStr.length;
      String denomName;
      if (fLen == 1) {
        denomName = 'دهم';
      } else if (fLen == 2) {
        denomName = 'صدم';
      } else {
        final grp = fLen ~/ 3;
        final rem = fLen % 3;
        final baseUnit = grp < _scaleNames.length
            ? _scaleNames[grp].split(' ')[0]
            : '۱۰ به توان ${grp * 3}';
        final prefix = rem == 1 ? 'ده‌' : (rem == 2 ? 'صد' : '');
        denomName = '$prefix${baseUnit}م';
      }

      String fracReadable = fracClean;
      if (fracClean.isNotEmpty) {
        final fGroups = <String>[];
        for (int i = fracClean.length; i > 0; i -= 3) {
          final start = (i - 3) < 0 ? 0 : (i - 3);
          fGroups.add(fracClean.substring(start, i));
        }
        final fParts = <String>[];
        for (int idx = fGroups.length - 1; idx >= 0; idx--) {
          final val = int.tryParse(fGroups[idx]) ?? 0;
          if (val == 0) continue;
          final u = idx < _scaleNames.length
              ? _scaleNames[idx].split(' ')[0]
              : '۱۰^${idx * 3}';
          fParts.add(u.isEmpty ? '$val' : '$val $u');
        }
        fracReadable = fParts.join(' و ');
      }

      widgets.add(
        Container(
          margin: const EdgeInsets.only(right: 4),
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
            color: _neonCyan.withOpacity(0.12),
            border: Border.all(color: _neonCyan),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            fracClean.isEmpty ? 'ممیز $fracStr' : 'ممیز $fracReadable $denomName',
            style: TextStyle(
              color: _neonCyan,
              fontWeight: FontWeight.w900,
              fontSize: 12.5,
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RichText(
          text: TextSpan(
            style: TextStyle(fontSize: 11.5, color: _mutedColor),
            children: [
              const TextSpan(text: '📏 تعداد ارقام صحیح: '),
              TextSpan(
                text: '$totalDigits رقم',
                style: TextStyle(
                  color: _neonCyan,
                  fontWeight: FontWeight.w900,
                ),
              ),
              if (totalDigits >= 10)
                const TextSpan(text: ' 🔥 (عبور از مرز میلیارد!)'),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 4,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: widgets,
        ),
      ],
    );
  }

  Widget _topBtn({
    required String label,
    required VoidCallback onTap,
    bool highlight = false,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: _screenBg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: highlight ? _neonPurple : _screenBorder,
            width: 1.5,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w800,
            color: highlight ? _neonPurple : _textColor,
          ),
        ),
      ),
    );
  }

  Widget _keyBtn(
    String label,
    VoidCallback onTap, {
    String type = 'num',
    double? height,
  }) {
    Color bg = _btnBg;
    Color fg = _textColor;
    Color border = _mutedColor.withOpacity(0.18);
    double fontSize = _isScientific ? 19 : 22;
    Gradient? grad;

    if (type == 'op') {
      bg = _btnOpBg;
      fg = _neonPurple;
      border = _neonPurple.withOpacity(0.35);
      fontSize = _isScientific ? 21 : 24;
    } else if (type == 'sci') {
      bg = _btnSciBg;
      fg = _neonCyan;
      border = _neonCyan.withOpacity(0.30);
      fontSize = 15;
    } else if (type == 'ac') {
      bg = const Color(0xFFEF4444).withOpacity(0.15);
      fg = const Color(0xFFEF4444);
      border = const Color(0xFFEF4444).withOpacity(0.35);
      fontSize = 19;
    } else if (type == 'del') {
      bg = _neonOrange.withOpacity(0.15);
      fg = _neonOrange;
      border = _neonOrange.withOpacity(0.35);
      fontSize = 19;
    } else if (type == 'zeros') {
      fg = _neonGold;
      fontSize = 16;
    } else if (type == 'eq') {
      fg = const Color(0xFF070A12);
      fontSize = 26;
      border = Colors.transparent;
      grad = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFFF97316), Color(0xFFFBBF24)],
      );
    }

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Ink(
          height: height ?? (_isScientific ? 46 : 58),
          decoration: BoxDecoration(
            color: grad == null ? bg : null,
            gradient: grad,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: border),
          ),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                color: fg,
                fontSize: fontSize,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRow(List<Widget> children) {
    final spaced = <Widget>[];
    for (int i = 0; i < children.length; i++) {
      spaced.add(Expanded(child: children[i]));
      if (i < children.length - 1) {
        spaced.add(const SizedBox(width: 8));
      }
    }
    return Row(children: spaced);
  }

  @override
  Widget build(BuildContext context) {
    final resLen = _displayResult.length;
    final resFontSize = resLen > 36 ? 18.0 : (resLen > 20 ? 22.0 : 27.0);

    return Scaffold(
      backgroundColor: _bg,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '👽 MegaCalc',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w900,
                      color: _neonCyan,
                    ),
                  ),
                  Row(
                    children: [
                      _topBtn(
                        label: '🔄 تبدیل',
                        onTap: _openConversionsModal,
                        highlight: true,
                      ),
                      const SizedBox(width: 5),
                      _topBtn(
                        label: '🕒',
                        onTap: _openHistoryModal,
                      ),
                      const SizedBox(width: 5),
                      _topBtn(
                        label: _isScientific ? '🔢 ساده' : '🔬 علمی',
                        onTap: () =>
                            setState(() => _isScientific = !_isScientific),
                        highlight: _isScientific,
                      ),
                      const SizedBox(width: 5),
                      _topBtn(
                        label: '📱 اپ‌ها',
                        onTap: _openOtherAppsModal,
                      ),
                      const SizedBox(width: 5),
                      _topBtn(label: '📋', onTap: _copyExactResult),
                      const SizedBox(width: 5),
                      _topBtn(
                        label: _isLight ? '🌙' : '☀️',
                        onTap: _toggleTheme,
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Expanded(
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: _screenBg,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: _screenBorder, width: 1.5),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Flexible(
                        child: SingleChildScrollView(
                          reverse: true,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Directionality(
                                textDirection: TextDirection.ltr,
                                child: Text(
                                  _formatExpression(_rawExpression),
                                  textAlign: TextAlign.right,
                                  style: TextStyle(
                                    fontSize: 18,
                                    color: _mutedColor,
                                    height: 1.4,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Directionality(
                                textDirection: TextDirection.ltr,
                                child: Text(
                                  _displayResult,
                                  textAlign: TextAlign.right,
                                  style: TextStyle(
                                    fontSize: resFontSize,
                                    fontWeight: FontWeight.w900,
                                    color: _errorMsg != null
                                        ? const Color(0xFFEF4444)
                                        : _neonCyan,
                                    height: 1.3,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Divider(
                        color: _mutedColor.withOpacity(0.28),
                        height: 14,
                      ),
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: _isScientific ? 95 : 130,
                        ),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: _wordsBg,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: _wordsBorder),
                          ),
                          child: SingleChildScrollView(
                            child: _buildWordsBreakdown(),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Directionality(
                textDirection: TextDirection.ltr,
                child: Column(
                  children: [
                    if (_isScientific) ...[
                      _buildRow([
                        _keyBtn(
                          _isDeg ? 'DEG' : 'RAD',
                          () {
                            setState(() => _isDeg = !_isDeg);
                            _recalculate();
                          },
                          type: 'sci',
                          height: 40,
                        ),
                        _keyBtn('sin', () => _appendText('sin('),
                            type: 'sci', height: 40),
                        _keyBtn('cos', () => _appendText('cos('),
                            type: 'sci', height: 40),
                        _keyBtn('tan', () => _appendText('tan('),
                            type: 'sci', height: 40),
                        _keyBtn('π', () => _appendText('π'),
                            type: 'sci', height: 40),
                      ]),
                      const SizedBox(height: 7),
                      _buildRow([
                        _keyBtn('x^y', () => _appendOp('^'),
                            type: 'sci', height: 40),
                        _keyBtn('√x', () => _appendText('√('),
                            type: 'sci', height: 40),
                        _keyBtn('x!', () => _appendText('!'),
                            type: 'sci', height: 40),
                        _keyBtn('log', () => _appendText('log('),
                            type: 'sci', height: 40),
                        _keyBtn('ln', () => _appendText('ln('),
                            type: 'sci', height: 40),
                      ]),
                      const SizedBox(height: 7),
                      _buildRow([
                        _keyBtn('(', () => _appendText('('),
                            type: 'sci', height: 40),
                        _keyBtn(')', () => _appendText(')'),
                            type: 'sci', height: 40),
                        _keyBtn('%', () => _appendText('%'),
                            type: 'sci', height: 40),
                        _keyBtn('e', () => _appendText('e'),
                            type: 'sci', height: 40),
                        _keyBtn('1/x', () => _appendText('1÷('),
                            type: 'sci', height: 40),
                      ]),
                      const SizedBox(height: 8),
                    ],
                    _buildRow([
                      _keyBtn('C', _clearAll, type: 'ac'),
                      _keyBtn('⌫', _backspace, type: 'del'),
                      _keyBtn(
                        _isScientific ? '000' : '%',
                        () => _appendText(_isScientific ? '000' : '%'),
                        type: _isScientific ? 'zeros' : 'op',
                      ),
                      _keyBtn('÷', () => _appendOp('÷'), type: 'op'),
                    ]),
                    const SizedBox(height: 8),
                    _buildRow([
                      _keyBtn('7', () => _appendText('7')),
                      _keyBtn('8', () => _appendText('8')),
                      _keyBtn('9', () => _appendText('9')),
                      _keyBtn('×', () => _appendOp('×'), type: 'op'),
                    ]),
                    const SizedBox(height: 8),
                    _buildRow([
                      _keyBtn('4', () => _appendText('4')),
                      _keyBtn('5', () => _appendText('5')),
                      _keyBtn('6', () => _appendText('6')),
                      _keyBtn('−', () => _appendOp('-'), type: 'op'),
                    ]),
                    const SizedBox(height: 8),
                    _buildRow([
                      _keyBtn('1', () => _appendText('1')),
                      _keyBtn('2', () => _appendText('2')),
                      _keyBtn('3', () => _appendText('3')),
                      _keyBtn('+', () => _appendOp('+'), type: 'op'),
                    ]),
                    const SizedBox(height: 8),
                    _buildRow([
                      _keyBtn('00', () => _appendText('00'), type: 'zeros'),
                      _keyBtn('0', () => _appendText('0')),
                      _keyBtn('.', _appendDot),
                      _keyBtn('=', _lockResult, type: 'eq'),
                    ]),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// =====================================================================
// ویجت جدید برای تبدیل واحدها
// =====================================================================
class _ConversionsWidget extends StatefulWidget {
  final Color modalBg;
  final Color neonCyan;
  final Color textColor;
  final Color mutedColor;
  final bool isLight;

  const _ConversionsWidget({
    required this.modalBg,
    required this.neonCyan,
    required this.textColor,
    required this.mutedColor,
    required this.isLight,
  });

  @override
  State<_ConversionsWidget> createState() => _ConversionsWidgetState();
}

class _ConversionsWidgetState extends State<_ConversionsWidget> {
  String _selectedCategory = 'طول';
  String _fromUnit = 'متر';
  String _toUnit = 'سانتی‌متر';
  final TextEditingController _controller = TextEditingController(text: '1');
  String _result = '100';

  final Map<String, Map<String, double>> _conversionFactors = {
    'طول': {
      'متر': 1.0,
      'کیلومتر': 1000.0,
      'سانتی‌متر': 0.01,
      'میلی‌متر': 0.001,
      'اینچ': 0.0254,
      'فوت': 0.3048,
    },
    'وزن': {
      'کیلوگرم': 1.0,
      'گرم': 0.001,
      'میلی‌گرم': 0.000001,
      'پوند': 0.45359237,
      'اونس': 0.028349523125,
    },
    'دما': {
      'سلسیوس': 1.0,
      'فارنهایت': 1.0,
      'کلوین': 1.0,
    }
  };

  void _convert() {
    final input = double.tryParse(_controller.text);
    if (input == null) {
      setState(() => _result = 'خطا');
      return;
    }

    double output = 0;
    if (_selectedCategory == 'دما') {
      double c = 0;
      if (_fromUnit == 'سلسیوس') c = input;
      if (_fromUnit == 'فارنهایت') c = (input - 32) * 5 / 9;
      if (_fromUnit == 'کلوین') c = input - 273.15;

      if (_toUnit == 'سلسیوس') output = c;
      if (_toUnit == 'فارنهایت') output = (c * 9 / 5) + 32;
      if (_toUnit == 'کلوین') output = c + 273.15;
    } else {
      final factors = _conversionFactors[_selectedCategory]!;
      final valInBase = input * factors[_fromUnit]!;
      output = valInBase / factors[_toUnit]!;
    }

    // فرمت کردن خروجی برای حذف صفرهای اضافی
    String resStr = output.toStringAsFixed(6);
    resStr = resStr.replaceFirst(RegExp(r'\.?0+$'), '');
    setState(() => _result = resStr);
  }

  @override
  Widget build(BuildContext context) {
    final units = _conversionFactors[_selectedCategory]!.keys.toList();
    if (!units.contains(_fromUnit)) _fromUnit = units[0];
    if (!units.contains(_toUnit)) _toUnit = units[1];

    return SafeArea(
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
              16, 16, 16, MediaQuery.of(context).viewInsets.bottom + 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '🔄 تبدیل واحدها',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  color: widget.neonCyan,
                ),
              ),
              const SizedBox(height: 16),

              // انتخاب دسته‌بندی
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: _conversionFactors.keys.map((cat) {
                  final isSel = _selectedCategory == cat;
                  return ChoiceChip(
                    label: Text(cat),
                    selected: isSel,
                    selectedColor: widget.neonCyan.withOpacity(0.3),
                    labelStyle: TextStyle(
                      color: isSel ? widget.neonCyan : widget.textColor,
                      fontWeight: FontWeight.bold,
                    ),
                    onSelected: (val) {
                      if (val) {
                        setState(() {
                          _selectedCategory = cat;
                          _fromUnit = _conversionFactors[cat]!.keys.first;
                          _toUnit = _conversionFactors[cat]!.keys.last;
                          _convert();
                        });
                      }
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 20),

              // ورودی
              TextField(
                controller: _controller,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true, signed: true),
                style: TextStyle(
                    color: widget.textColor,
                    fontSize: 20,
                    fontWeight: FontWeight.bold),
                decoration: InputDecoration(
                  labelText: 'مقدار ورودی',
                  labelStyle: TextStyle(color: widget.mutedColor),
                  filled: true,
                  fillColor: widget.isLight
                      ? Colors.grey.shade100
                      : const Color(0xFF162035),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
                onChanged: (_) => _convert(),
              ),
              const SizedBox(height: 16),

              // انتخاب از واحد به واحد
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      value: _fromUnit,
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: widget.isLight
                            ? Colors.grey.shade100
                            : const Color(0xFF162035),
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide.none),
                      ),
                      dropdownColor: widget.modalBg,
                      style: TextStyle(color: widget.textColor),
                      items: units.map((u) => DropdownMenuItem(
                          value: u,
                          child: Text(u,
                              style: TextStyle(color: widget.textColor)))).toList(),
                      onChanged: (val) {
                        if (val != null) {
                          setState(() => _fromUnit = val);
                          _convert();
                        }
                      },
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8.0),
                    child: Icon(Icons.arrow_back,
                        color: widget.neonCyan), // چون RTL هست، فلش به چپ معنی "به" رو میده
                  ),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      value: _toUnit,
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: widget.isLight
                            ? Colors.grey.shade100
                            : const Color(0xFF162035),
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide.none),
                      ),
                      dropdownColor: widget.modalBg,
                      style: TextStyle(color: widget.textColor),
                      items: units.map((u) => DropdownMenuItem(
                          value: u,
                          child: Text(u,
                              style: TextStyle(color: widget.textColor)))).toList(),
                      onChanged: (val) {
                        if (val != null) {
                          setState(() => _toUnit = val);
                          _convert();
                        }
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 24),

              // نمایش نتیجه
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: widget.neonCyan.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: widget.neonCyan.withOpacity(0.4)),
                ),
                child: Column(
                  children: [
                    Text('نتیجه تبدیل:',
                        style:
                            TextStyle(color: widget.mutedColor, fontSize: 13)),
                    const SizedBox(height: 4),
                    Directionality(
                      textDirection: TextDirection.ltr,
                      child: Text(
                        '$_result $_toUnit',
                        style: TextStyle(
                          color: widget.neonCyan,
                          fontSize: 24,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],
          ),
        ),
      ),
    );
  }
}
