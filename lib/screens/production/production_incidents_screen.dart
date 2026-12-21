import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../models/production.dart';
import '../../services/app_state.dart';
import '../../services/arabic_format.dart';
import '../../services/auth_service.dart';
import '../../services/constants.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import 'machine_qr_scanner_screen.dart';

/// بلاغات أعطال/توقف قسم الإنتاج — مربوطة بمسار /production/incidents
/// الموجود فعليًا على سيرفر صيانتي المحلي. كل قسم (مصنع رجال/نساء) يرى
/// فقط بلاغات خطوطه، فتبقى إدارة كل قسم مستقلة عن الآخر.
///
/// يدعم النموذج أيضًا اختيار معدة من قائمة معدات القسم (تُدار من شاشة
/// ProductionEquipmentScreen) وإرفاق صورة اختيارية للعطل — كلاهما يظهر
/// تلقائيًا في رسالة واتساب "بلاغ عطل مفاجئ" (راجع services/notifications.js
/// على السيرفر).
/// قيم خاصة في قوائم الاختيار.
const _kNoLine = '__no_line__';
const _kNoMachine = '__no_machine__';

class ProductionIncidentsScreen extends StatefulWidget {
  final String facility;
  /// ماكينة من رابط ملصق QR: يفتح بلاغ جديد عليها مباشرة.
  final MachineQrResult? initialMachine;
  /// شاشة المشغّل: «بلاغاتي» (السيرفر يرجّع بلاغاته هو بس)، بدون حذف أو إنهاء توقف، وفيها تسجيل خروج.
  final bool operatorMode;
  const ProductionIncidentsScreen({super.key, required this.facility, this.initialMachine, this.operatorMode = false});

  @override
  State<ProductionIncidentsScreen> createState() => _ProductionIncidentsScreenState();
}

class _ProductionIncidentsScreenState extends State<ProductionIncidentsScreen> {
  @override
  void initState() {
    super.initState();
    Future.microtask(() async {
      final appState = context.read<AppState>();
      appState.reloadIncidents();
      if (widget.initialMachine == null) {
        appState.reloadEquipment();
        return;
      }
      await Future.wait([appState.reloadProductionLines(), appState.reloadEquipment()]);
      if (!mounted) return;
      final r = widget.initialMachine!;
      final e = r.findIn(appState.equipment);
      if (e == null) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_notFoundText(r))));
        return;
      }
      await _openForm(context, preset: e);
    });
  }

  /// يمسح ملصق الماكينة ثم يفتح البلاغ وفيه المصنع والخط والماكينة جاهزة.
  Future<void> _scanThenOpenForm(BuildContext context) async {
    final appState = context.read<AppState>();
    final r = await MachineQrScannerScreen.open(context);
    if (r == null || !context.mounted) return;
    final e = r.findIn(appState.equipment);
    if (e == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_notFoundText(r))));
      return;
    }
    await _openForm(context, preset: e);
  }

  static String _notFoundText(MachineQrResult r) =>
      r.code != null ? 'ما لقيت ماكينة فعّالة بالكود ${r.code}' : 'ما لقيت الماكينة اللي على الملصق';

  Future<void> _openForm(BuildContext context, {Equipment? preset}) async {
    final appState = context.read<AppState>();
    // مستخدم مقيَّد بمصنع: مصنعه ثابت. غيره يختار المصنع ثم الخط.
    final lockedFactory = context.read<AuthService>().currentUser?.productionFacility;
    String factory = lockedFactory ?? widget.facility;
    final descCtrl = TextEditingController();
    final batchCtrl = TextEditingController();
    // الخط: id الخط أو _kNoLine («بدون خط (مرافق عامة)»)، ثم الموقع للبلاغ بدون خط.
    String? selectedLineId;
    String? selectedSite;
    // تصنيف حدة العطل — يظهر لاحقًا في رسالة واتساب "بلاغ عطل مفاجئ" (اختياري).
    String? selectedSeverity;
    String? selectedEquipmentId;
    Uint8List? photoBytes;
    String? photoDataUrl;
    bool submitting = false;
    String? error;

    // تعبئة المصنع والخط والماكينة من ملصق QR. ترجع رسالة خطأ أو null.
    String? applyMachine(Equipment e) {
      if (e.lineId != null) {
        final lines = appState.productionLines.where((l) => l.id == e.lineId).toList();
        if (lines.isEmpty) return 'خط الماكينة ${e.label} مو موجود في القائمة';
        final lineFactory = lines.first.location;
        if (lockedFactory != null && lineFactory != lockedFactory) {
          return 'الماكينة ${e.label} في $lineFactory، وحسابك على $lockedFactory';
        }
        factory = lineFactory;
        selectedLineId = e.lineId;
        selectedSite = null;
      } else {
        selectedLineId = _kNoLine;
        selectedSite = e.section == 'mixing'
            ? 'منطقة الخلط'
            : e.section == 'forming'
                ? 'منطقة تكوير المعمول'
                : 'أخرى';
      }
      selectedEquipmentId = e.id;
      return null;
    }

    if (preset != null) error = applyMachine(preset);

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          Future<void> pickPhoto(ImageSource source) async {
            try {
              final picked = await ImagePicker().pickImage(source: source, maxWidth: 2000, imageQuality: 90);
              if (picked == null) return;
              final bytes = await picked.readAsBytes();
              final name = picked.name.toLowerCase();
              final ext = name.endsWith('.png') ? 'png' : (name.endsWith('.webp') ? 'webp' : 'jpeg');
              setSheetState(() {
                photoBytes = bytes;
                photoDataUrl = 'data:image/$ext;base64,${base64Encode(bytes)}';
              });
            } catch (e) {
              setSheetState(() => error = 'تعذّر اختيار الصورة: $e');
            }
          }

          void showPhotoSourceSheet() {
            showModalBottomSheet(
              context: ctx,
              builder: (sheetCtx) => SafeArea(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ListTile(
                      leading: const Icon(Icons.photo_camera_outlined),
                      title: const Text('التقاط صورة بالكاميرا'),
                      onTap: () {
                        Navigator.of(sheetCtx).pop();
                        pickPhoto(ImageSource.camera);
                      },
                    ),
                    ListTile(
                      leading: const Icon(Icons.photo_library_outlined),
                      title: const Text('اختيار من المعرض'),
                      onTap: () {
                        Navigator.of(sheetCtx).pop();
                        pickPhoto(ImageSource.gallery);
                      },
                    ),
                  ],
                ),
              ),
            );
          }

          // خطوط المصنع من القائمة الرسمية: اللي فيها مكائن أولًا بالرقم، ثم اللي بدون مكائن.
          final factoryLines = appState.productionLines.where((l) => l.location == factory && l.lineNo != null).toList()
            ..sort((a, b) {
              final ea = a.machineCount == 0 ? 1 : 0;
              final eb = b.machineCount == 0 ? 1 : 0;
              if (ea != eb) return ea.compareTo(eb);
              return a.lineNo!.compareTo(b.lineNo!);
            });
          final noLine = selectedLineId == _kNoLine;
          // مكائن الخط المختار فقط — أو مكائن «بدون خط» حسب الموقع.
          final machines = appState.equipment.where((e) {
            if (selectedLineId == null || !e.active || e.section == null) return false;
            if (!noLine) return e.lineId == selectedLineId;
            if (e.lineId != null) return false;
            if (selectedSite == 'منطقة الخلط') return e.section == 'mixing';
            if (selectedSite == 'منطقة تكوير المعمول') return e.section == 'forming';
            return true;
          }).toList()
            ..sort(compareMachines);
          final showMachines = selectedLineId != null && (!noLine || selectedSite != null);
          final canSubmit = showMachines && selectedEquipmentId != null && descCtrl.text.trim().isNotEmpty;

          return Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
            child: Container(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
              decoration: const BoxDecoration(
                color: AppColors.background,
                borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('بلاغ عطل جديد',
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.qr_code_scanner),
                      label: const Text('امسح ملصق الماكينة'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.production,
                        side: const BorderSide(color: AppColors.production),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      onPressed: () async {
                        final r = await MachineQrScannerScreen.open(ctx);
                        if (r == null) return;
                        final e = r.findIn(appState.equipment);
                        setSheetState(() => error = e == null ? _notFoundText(r) : applyMachine(e));
                      },
                    ),
                    const SizedBox(height: 16),
                    if (lockedFactory == null) ...[
                      const Align(alignment: Alignment.centerRight, child: Text('المصنع', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        children: ['مصنع النساء', 'مصنع الرجال'].map((f) {
                          return ChoiceChip(
                            label: Text(f),
                            selected: factory == f,
                            selectedColor: AppColors.production.withOpacity(0.22),
                            onSelected: (_) => setSheetState(() {
                              factory = f;
                              selectedLineId = null;
                              selectedSite = null;
                              selectedEquipmentId = null;
                            }),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 12),
                    ],
                    const Align(alignment: Alignment.centerRight, child: Text('الخط', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                    const SizedBox(height: 6),
                    DropdownButtonFormField<String>(
                      value: selectedLineId,
                      isExpanded: true,
                      decoration: _decoration(hint: 'اختر الخط'),
                      items: [
                        ...factoryLines.map((l) => DropdownMenuItem<String>(
                              value: l.id,
                              child: Text(
                                l.machineCount == 0 ? '${l.name} — بدون مكائن' : l.name,
                                style: TextStyle(color: l.machineCount == 0 ? AppColors.textMuted : null),
                              ),
                            )),
                        const DropdownMenuItem<String>(value: _kNoLine, child: Text('بدون خط (مرافق عامة)')),
                      ],
                      onChanged: (v) => setSheetState(() {
                        selectedLineId = v;
                        selectedSite = null;
                        selectedEquipmentId = null;
                      }),
                    ),
                    const SizedBox(height: 12),
                    if (noLine) ...[
                      const Align(alignment: Alignment.centerRight, child: Text('الموقع', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                      const SizedBox(height: 6),
                      DropdownButtonFormField<String>(
                        value: selectedSite,
                        isExpanded: true,
                        decoration: _decoration(hint: 'اختر الموقع'),
                        items: kNoLineSites
                            .map((s) => DropdownMenuItem<String>(
                                  value: s,
                                  child: Text(
                                    s == 'المصنع عامة' ? 'المصنع عامة (كهرباء، هواء مضغوط، تكييف، إضاءة، مصعد البضائع)' : s,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ))
                            .toList(),
                        onChanged: (v) => setSheetState(() {
                          selectedSite = v;
                          selectedEquipmentId = null;
                        }),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (showMachines) ...[
                      const Align(alignment: Alignment.centerRight, child: Text('الماكينة', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                      const SizedBox(height: 6),
                      DropdownButtonFormField<String>(
                        value: selectedEquipmentId,
                        isExpanded: true,
                        decoration: _decoration(hint: 'اختر الماكينة'),
                        items: [
                          for (final sec in kMachineSectionOrder)
                            if (machines.any((e) => e.section == sec)) ...[
                              DropdownMenuItem<String>(
                                value: '__sec_$sec',
                                enabled: false,
                                child: Text(kMachineSectionNames[sec] ?? sec,
                                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppColors.production)),
                              ),
                              ...machines.where((e) => e.section == sec).map((e) => DropdownMenuItem<String>(
                                    value: e.id,
                                    child: Text(e.label, overflow: TextOverflow.ellipsis),
                                  )),
                            ],
                          DropdownMenuItem<String>(
                            value: _kNoMachine,
                            child: Text(noLine ? 'بدون ماكينة' : 'عطل عام في الخط (بدون ماكينة)'),
                          ),
                        ],
                        onChanged: (v) => setSheetState(() => selectedEquipmentId = v),
                      ),
                      if (selectedEquipmentId == _kNoMachine)
                        const Padding(
                          padding: EdgeInsets.only(top: 6),
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: Text('بلاغ بدون ماكينة: وصف العطل إجباري.', style: TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
                          ),
                        ),
                      const SizedBox(height: 12),
                    ],
                    const Align(alignment: Alignment.centerRight, child: Text('وصف العطل', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                    const SizedBox(height: 6),
                    TextField(
                      controller: descCtrl,
                      maxLines: 3,
                      decoration: _decoration(hint: 'مثال: توقف مفاجئ بسبب عطل ميكانيكي في السير'),
                      onChanged: (_) => setSheetState(() {}),
                    ),
                    const SizedBox(height: 12),
                    const Align(alignment: Alignment.centerRight, child: Text('نوع العطل (اختياري)', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: const [
                        MapEntry('simple', 'بسيط'),
                        MapEntry('medium', 'متوسط'),
                        MapEntry('critical', 'حرج'),
                      ].map((entry) {
                        final selected = selectedSeverity == entry.key;
                        return ChoiceChip(
                          label: Text(entry.value),
                          selected: selected,
                          selectedColor: AppColors.production.withOpacity(0.22),
                          onSelected: (_) => setSheetState(() => selectedSeverity = selected ? null : entry.key),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 12),
                    const Align(alignment: Alignment.centerRight, child: Text('رقم الباتش المتوقع (اختياري)', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                    const SizedBox(height: 6),
                    TextField(
                      controller: batchCtrl,
                      decoration: _decoration(hint: 'مثال: B-2026-0150'),
                    ),
                    const SizedBox(height: 4),
                    const Align(
                      alignment: Alignment.centerRight,
                      child: Text(
                        'لو تعرف رقم الباتش الذي تأثر بهذا العطل ولم يُسجَّل بعد، اكتبه هنا — سيُربط به تلقائيًا فور تسجيله لاحقًا بنفس الرقم.',
                        textAlign: TextAlign.right,
                        style: TextStyle(fontSize: 11, color: AppColors.textMuted),
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Align(alignment: Alignment.centerRight, child: Text('صورة العطل (اختياري)', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                    const SizedBox(height: 8),
                    _ReportPhotoPicker(bytes: photoBytes, onTap: showPhotoSourceSheet),
                    if (error != null) ...[
                      const SizedBox(height: 10),
                      InfoNote(text: error!, color: const Color(0xFFB3261E), icon: Icons.error_outline),
                    ],
                    const SizedBox(height: 18),
                    PrimaryButton(
                      label: 'إرسال البلاغ',
                      color: AppColors.production,
                      onPressed: submitting || !canSubmit
                          ? null
                          : () async {
                              setSheetState(() {
                                submitting = true;
                                error = null;
                              });
                              try {
                                await appState.addIncidentCloud(
                                  lineId: noLine ? null : selectedLineId,
                                  equipmentId: selectedEquipmentId == _kNoMachine ? null : selectedEquipmentId,
                                  site: noLine ? selectedSite : null,
                                  description: descCtrl.text.trim(),
                                  severity: selectedSeverity,
                                  photo: photoDataUrl,
                                  expectedBatchNumber: batchCtrl.text.trim().isEmpty
                                      ? null
                                      : batchCtrl.text.trim(),
                                );
                                if (ctx.mounted) Navigator.of(ctx).pop();
                              } catch (e) {
                                setSheetState(() {
                                  submitting = false;
                                  error = 'تعذّر إرسال البلاغ: $e';
                                });
                              }
                            },
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context, Incident incident) async {
    final appState = context.read<AppState>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف البلاغ؟'),
        content: const Text('سيُحذف هذا البلاغ نهائيًا.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('إلغاء')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('حذف', style: TextStyle(color: Color(0xFFB3261E)))),
        ],
      ),
    );
    if (ok == true) await appState.removeIncidentCloud(incident.id);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final lineIds = state.linesByFacility(widget.facility).map((l) => l.id).toSet();
    // بلاغات خطوط هذا المصنع، وبلاغات «بدون خط (مرافق عامة)».
    final incidents = widget.operatorMode
        ? state.incidents.toList()
        : state.incidents
        .where((i) => i.lineId != null ? lineIds.contains(i.lineId) : kNoLineSites.contains(i.facility))
        .toList();

    return Scaffold(
      appBar: ScreenTopBar(
        title: widget.operatorMode ? 'بلاغاتي' : 'بلاغات ${widget.facility}',
        actions: [
          IconButton(
            tooltip: 'مسح ملصق ماكينة ورفع بلاغ',
            icon: const Icon(Icons.qr_code_scanner),
            onPressed: () => _scanThenOpenForm(context),
          ),
          if (widget.operatorMode)
            IconButton(
              tooltip: 'تسجيل الخروج',
              icon: const Icon(Icons.logout),
              onPressed: () => context.read<AuthService>().signOut(),
            ),
        ],
      ),
      body: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 90),
            child: RefreshIndicator(
              onRefresh: () => state.reloadIncidents(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 14),
                  if (state.incidentsError != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: InfoNote(text: state.incidentsError!, color: const Color(0xFFB3261E), icon: Icons.error_outline),
                    ),
                  Expanded(
                    child: !state.incidentsLoaded && state.incidentsError == null
                        ? const Center(child: CircularProgressIndicator())
                        : incidents.isEmpty
                            ? const Center(child: Text('لا توجد بلاغات في هذا القسم — اضغط + للإضافة', style: TextStyle(color: AppColors.textMuted)))
                            : ListView.separated(
                                itemCount: incidents.length,
                                separatorBuilder: (_, __) => const SizedBox(height: 10),
                                itemBuilder: (context, i) {
                                  final incident = incidents[i];
                                  final lineName = incident.lineId != null
                                      ? (state.productionLines.where((l) => l.id == incident.lineId).isEmpty
                                          ? incident.lineName
                                          : state.lineById(incident.lineId!).name)
                                      : null;
                                  return Container(
                                    padding: const EdgeInsets.all(14),
                                    decoration: BoxDecoration(color: AppColors.surface, border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(16)),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(lineName ?? 'بدون خط محدد', style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold)),
                                            ),
                                            if (incident.severityLabel != null) ...[
                                              StatusPill(
                                                label: incident.severityLabel!,
                                                color: AppColors.textSecondary,
                                                background: AppColors.divider,
                                              ),
                                              const SizedBox(width: 6),
                                            ],
                                            StatusPill(
                                              label: incident.isOpen ? 'مفتوح' : 'مغلق',
                                              color: incident.isOpen ? const Color(0xFFB3261E) : const Color(0xFF2E7D32),
                                              background: (incident.isOpen ? const Color(0xFFB3261E) : const Color(0xFF2E7D32)).withOpacity(0.1),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 6),
                                        Text(incident.description, style: const TextStyle(fontSize: 13.5)),
                                        if (incident.equipmentName != null && incident.equipmentName!.isNotEmpty) ...[
                                          const SizedBox(height: 4),
                                          Text('المعدة: ${incident.equipmentName}', style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
                                        ],
                                        if (incident.expectedBatchNumber != null && incident.expectedBatchNumber!.isNotEmpty) ...[
                                          const SizedBox(height: 4),
                                          Text('الباتش المتوقع: ${incident.expectedBatchNumber}', style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
                                        ],
                                        const SizedBox(height: 8),
                                        Text(
                                          'بلّغ: ${incident.reportedBy} — ${ArabicFormat.dateTime(incident.reportedAt)} — توقف: ${ArabicFormat.duration(Duration(minutes: incident.downtimeMinutes))}',
                                          style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted),
                                        ),
                                        if (incident.photoPath != null) ...[
                                          const SizedBox(height: 8),
                                          PhotoThumbnailButton(url: '$kApiOrigin${incident.photoPath}'),
                                        ],
                                        const SizedBox(height: 8),
                                        Row(
                                          children: [
                                            if (incident.isOpen && !widget.operatorMode)
                                              TextButton.icon(
                                                onPressed: () => state.endIncidentDowntimeCloud(incident.id),
                                                icon: const Icon(Icons.check_circle_outline, size: 17),
                                                label: const Text('إنهاء التوقف'),
                                              ),
                                            const Spacer(),
                                            if (!widget.operatorMode)
                                            IconButton(
                                              icon: const Icon(Icons.delete_outline, size: 19, color: Color(0xFFB3261E)),
                                              onPressed: () => _confirmDelete(context, incident),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            bottom: 20,
            left: 20,
            child: FloatingActionButton(
              backgroundColor: AppColors.production,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
              onPressed: () => _openForm(context),
              child: const Icon(Icons.add, color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }
}

class _ReportPhotoPicker extends StatelessWidget {
  final Uint8List? bytes;
  final VoidCallback onTap;

  const _ReportPhotoPicker({required this.bytes, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Container(
        height: 140,
        width: double.infinity,
        decoration: BoxDecoration(
          color: AppColors.surface,
          border: Border.all(color: bytes != null ? AppColors.production : AppColors.border, width: bytes != null ? 1.6 : 1),
          borderRadius: BorderRadius.circular(14),
        ),
        clipBehavior: Clip.antiAlias,
        child: bytes != null
            ? Stack(
                fit: StackFit.expand,
                children: [
                  Image.memory(bytes!, fit: BoxFit.cover),
                  Positioned(
                    bottom: 8,
                    left: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(color: Colors.black.withOpacity(0.55), borderRadius: BorderRadius.circular(10)),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.refresh, size: 14, color: Colors.white),
                          SizedBox(width: 6),
                          Text('تغيير الصورة', style: TextStyle(fontSize: 11.5, color: Colors.white)),
                        ],
                      ),
                    ),
                  ),
                ],
              )
            : const Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.add_a_photo_outlined, size: 26, color: AppColors.textMuted),
                    SizedBox(height: 8),
                    Text('التقاط أو اختيار صورة', style: TextStyle(fontSize: 12.5, color: AppColors.textMuted)),
                  ],
                ),
              ),
      ),
    );
  }
}

InputDecoration _decoration({String? hint}) {
  return InputDecoration(
    hintText: hint,
    filled: true,
    fillColor: AppColors.background,
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: const BorderSide(color: AppColors.border)),
    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: const BorderSide(color: AppColors.border)),
  );
}
