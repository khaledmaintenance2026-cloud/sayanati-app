import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../screens/production/machine_qr_scanner_screen.dart';

/// رابط ملصق الماكينة: https://app.almas2.com/app/?machine=401
/// (أو ?serial=... للماكينة اللي ما لها كود).
///
/// من يمسح الملصق بكاميرا جواله يفتح موقع صيانتي؛ إذا ما كان مسجّل دخول
/// يطلب منه الدخول أو التسجيل أولًا، وبعد الدخول يفتح بلاغ عطل على الماكينة.
/// نحفظ الماكينة المطلوبة في التخزين المحلي حتى ما تضيع أثناء الدخول.
class MachineLink {
  static const _key = 'pending_machine_link';
  static const _maxAge = Duration(minutes: 30);

  /// يقرأ الماكينة من رابط الصفحة عند فتح الموقع (الويب فقط).
  static Future<void> captureFromUrl() async {
    if (!kIsWeb) return;
    try {
      final q = Uri.base.queryParameters;
      final code = (q['machine'] ?? '').trim();
      final serial = (q['serial'] ?? '').trim();
      if (code.isEmpty && serial.isEmpty) return;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, '$code|$serial|${DateTime.now().millisecondsSinceEpoch}');
    } catch (_) {}
  }

  /// يرجّع الماكينة المنتظرة (إن وُجدت ولم تتجاوز 30 دقيقة) ويمسحها.
  static Future<MachineQrResult?> take() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final v = prefs.getString(_key);
      if (v == null) return null;
      await prefs.remove(_key);
      final parts = v.split('|');
      if (parts.length < 3) return null;
      final at = DateTime.fromMillisecondsSinceEpoch(int.tryParse(parts[2]) ?? 0);
      if (DateTime.now().difference(at) > _maxAge) return null;
      final code = parts[0].trim();
      final serial = parts[1].trim();
      if (code.isEmpty && serial.isEmpty) return null;
      return MachineQrResult(code: code.isEmpty ? null : code, serial: serial.isEmpty ? null : serial);
    } catch (_) {
      return null;
    }
  }
}
