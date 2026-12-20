import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../models/production.dart';
import '../../theme/app_theme.dart';

/// ما يقرأه الماسح من ملصق الماكينة: رابط صيانتي (?machine=الكود)،
/// أو الصيغة القديمة «SIANATY|الكود|الرقم التسلسلي».
class MachineQrResult {
  final String? code;
  final String? serial;
  const MachineQrResult({this.code, this.serial});

  /// يقبل نص الملصق، أو كود مكتوب باليد مثل «401».
  static MachineQrResult? parse(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    // رابط الملصق: https://app.almas2.com/app/?machine=401 أو ?serial=...
    if (text.startsWith('http://') || text.startsWith('https://')) {
      final uri = Uri.tryParse(text);
      if (uri == null) return null;
      final code = (uri.queryParameters['machine'] ?? '').trim();
      final serial = (uri.queryParameters['serial'] ?? '').trim();
      if (code.isEmpty && serial.isEmpty) return null;
      return MachineQrResult(code: code.isEmpty ? null : code, serial: serial.isEmpty ? null : serial);
    }
    final parts = text.split('|');
    if (parts.length >= 2 && parts.first.trim().toUpperCase() == 'SIANATY') {
      final code = parts[1].trim();
      final serial = parts.length > 2 ? parts[2].trim() : '';
      if (code.isEmpty && serial.isEmpty) return null;
      return MachineQrResult(code: code.isEmpty ? null : code, serial: serial.isEmpty ? null : serial);
    }
    if (text.contains('|') || text.length > 20) return null;
    return MachineQrResult(code: text);
  }

  /// يدور الماكينة الفعّالة: بالكود أولًا، وإذا الملصق بدون كود فبالرقم التسلسلي.
  Equipment? findIn(List<Equipment> all) {
    final active = all.where((e) => e.active && e.section != null);
    if (code != null) {
      for (final e in active) {
        if ((e.code ?? '').trim() == code) return e;
      }
      return null;
    }
    if (serial != null) {
      for (final e in active) {
        if ((e.code ?? '').trim().isEmpty && (e.serial ?? '').trim().toLowerCase() == serial!.toLowerCase()) return e;
      }
    }
    return null;
  }
}

/// شاشة مسح ملصق QR الماكينة بالكاميرا (الجوال والموقع)، مع كتابة الكود يدويًا
/// لو الكاميرا ما اشتغلت أو الملصق تالف. ترجع MachineQrResult.
class MachineQrScannerScreen extends StatefulWidget {
  const MachineQrScannerScreen({super.key});

  static Future<MachineQrResult?> open(BuildContext context) {
    return Navigator.of(context).push<MachineQrResult>(
      MaterialPageRoute(builder: (_) => const MachineQrScannerScreen()),
    );
  }

  @override
  State<MachineQrScannerScreen> createState() => _MachineQrScannerScreenState();
}

class _MachineQrScannerScreenState extends State<MachineQrScannerScreen> {
  final _controller = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  final _codeCtrl = TextEditingController();
  bool _done = false;
  String? _message;

  @override
  void dispose() {
    _controller.dispose();
    _codeCtrl.dispose();
    super.dispose();
  }

  void _finish(MachineQrResult r) {
    if (_done) return;
    _done = true;
    Navigator.of(context).pop(r);
  }

  void _onDetect(BarcodeCapture capture) {
    for (final b in capture.barcodes) {
      final raw = b.rawValue;
      if (raw == null) continue;
      final r = MachineQrResult.parse(raw);
      final fromLabel = raw.toUpperCase().startsWith('SIANATY|') || raw.startsWith('http');
      if (r != null && fromLabel) {
        _finish(r);
        return;
      }
      if (mounted) setState(() => _message = 'هذا الرمز مو ملصق ماكينة من صيانتي');
    }
  }

  void _submitManual() {
    final r = MachineQrResult.parse(_codeCtrl.text);
    if (r == null) {
      setState(() => _message = 'اكتب كود الماكينة، مثال: 401');
      return;
    }
    _finish(r);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: const Text('مسح ملصق الماكينة'),
        backgroundColor: AppColors.production,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            tooltip: 'الفلاش',
            icon: const Icon(Icons.flash_on),
            onPressed: () => _controller.toggleTorch(),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Stack(
              alignment: Alignment.center,
              children: [
                MobileScanner(controller: _controller, onDetect: _onDetect),
                IgnorePointer(
                  child: Container(
                    width: 240,
                    height: 240,
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.white, width: 3),
                      borderRadius: BorderRadius.circular(18),
                    ),
                  ),
                ),
                Positioned(
                  bottom: 16,
                  left: 16,
                  right: 16,
                  child: Text(
                    _message ?? 'وجّه الكاميرا على رمز QR في ملصق الماكينة',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 14, shadows: [Shadow(blurRadius: 4)]),
                  ),
                ),
              ],
            ),
          ),
          Container(
            color: AppColors.background,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
            child: SafeArea(
              top: false,
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _codeCtrl,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _submitManual(),
                      decoration: const InputDecoration(
                        hintText: 'أو اكتب كود الماكينة (مثال: 401)',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: AppColors.production),
                    onPressed: _submitManual,
                    child: const Text('تم'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
