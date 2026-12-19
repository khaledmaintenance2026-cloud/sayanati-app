import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../models/inventory.dart';
import '../../models/maintenance_report.dart';
import '../../services/app_state.dart';
import '../../services/arabic_format.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';

/// استمارة «طلب قطعة من المخزون» (طلب خالد 2026-12-17): تُفتح من زر طلب قطعة
/// في شاشة إغلاق البلاغ ومن تبويب المخزون، بدل صفحة الكتالوج الخارجية.
/// الطلب يصل فورًا لجروب الصيانة ولأمين المخزون (واتساب + إشعار)، مربوطًا
/// بالبلاغ والخط والماكينة. لو القطعة غير متوفرة يحوّلها أمين المخزون من كرت
/// الطلب لطلب مشتريات (POST /inventory/part-requests/:id/to-purchase).
class PartRequestFormScreen extends StatefulWidget {
  final InventoryItem? preselected;
  final MaintenanceReport? workOrder;
  final String catalogUrl;

  const PartRequestFormScreen({super.key, this.preselected, this.workOrder, required this.catalogUrl});

  @override
  State<PartRequestFormScreen> createState() => _PartRequestFormScreenState();
}

/// صورة اختارها الفني: البايتات للمعاينة + data URL للإرسال.
class _PickedPhoto {
  final Uint8List bytes;
  final String dataUrl;
  _PickedPhoto(this.bytes, this.dataUrl);
}

const int _kMaxPhotos = 3;

class _PartRequestFormScreenState extends State<PartRequestFormScreen> {
  final List<_PickedPhoto> _photos = [];
  final _searchCtrl = TextEditingController();
  final _customNameCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  InventoryItem? _item;
  bool _custom = false;
  int _qty = 1;
  bool _needsDesign = false;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _item = widget.preselected;
    final appState = context.read<AppState>();
    if (!appState.inventoryItemsLoaded) appState.reloadInventoryItems();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _customNameCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  bool get _canSubmit => !_submitting && (_item != null || (_custom && _customNameCtrl.text.trim().isNotEmpty));

  Future<void> _submit() async {
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await context.read<AppState>().createPartRequest(
            itemId: _item?.id,
            itemName: _item == null ? _customNameCtrl.text.trim() : null,
            quantity: _qty,
            workOrderId: widget.workOrder?.id,
            notes: _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
            needsDesign: _item == null && _needsDesign,
            photos: _photos.map((p) => p.dataUrl).toList(),
          );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      setState(() {
        _submitting = false;
        _error = 'تعذّر إرسال الطلب: $e';
      });
    }
  }

  Future<void> _pickPhoto(ImageSource source) async {
    try {
      final picked = await ImagePicker().pickImage(source: source, maxWidth: 1600, imageQuality: 80);
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      final name = picked.name.toLowerCase();
      final ext = name.endsWith('.png') ? 'png' : name.endsWith('.webp') ? 'webp' : 'jpeg';
      setState(() => _photos.add(_PickedPhoto(bytes, 'data:image/$ext;base64,${base64Encode(bytes)}')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّر إضافة الصورة: $e')));
    }
  }

  void _photoSourceSheet() {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.photo_camera_outlined),
                title: const Text('تصوير بالكاميرا'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _pickPhoto(ImageSource.camera);
                },
              ),
              ListTile(
                leading: const Icon(Icons.photo_library_outlined),
                title: const Text('اختيار من المعرض'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _pickPhoto(ImageSource.gallery);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _photosRow() {
    return SizedBox(
      height: 92,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          for (int i = 0; i < _photos.length; i++)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 8),
              child: Stack(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.memory(_photos[i].bytes, width: 92, height: 92, fit: BoxFit.cover),
                  ),
                  PositionedDirectional(
                    top: 4,
                    end: 4,
                    child: InkWell(
                      onTap: () => setState(() => _photos.removeAt(i)),
                      child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                        child: const Icon(Icons.close, size: 14, color: Colors.white),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (_photos.length < _kMaxPhotos)
            InkWell(
              onTap: _photoSourceSheet,
              borderRadius: BorderRadius.circular(12),
              child: Container(
                width: 92,
                height: 92,
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  border: Border.all(color: AppColors.inventory.withOpacity(0.4)),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.add_a_photo_outlined, color: AppColors.inventory),
                    SizedBox(height: 4),
                    Text('إضافة صورة', style: TextStyle(fontSize: 11.5, color: AppColors.inventory)),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _openCatalog() async {
    final ok = await launchUrl(Uri.parse(widget.catalogUrl), mode: LaunchMode.externalApplication, webOnlyWindowName: '_blank');
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تعذّر فتح كتالوج المرجع')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    final wo = widget.workOrder;
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('طلب قطعة من المخزون'), centerTitle: true),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            if (wo != null) _WorkOrderCard(report: wo),
            if (wo != null) const SizedBox(height: 16),
            _label('القطعة', required: true),
            const SizedBox(height: 6),
            if (_item != null)
              _SelectedItemCard(item: _item!, onClear: () => setState(() => _item = null))
            else if (_custom) ...[
              TextField(
                controller: _customNameCtrl,
                autofocus: true,
                decoration: _decoration(hint: 'اكتب اسم القطعة ومواصفاتها', icon: Icons.edit_outlined),
                onChanged: (_) => setState(() {}),
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: () => setState(() => _custom = false),
                  icon: const Icon(Icons.search, size: 16),
                  label: const Text('ابحث في المخزون بدلًا من ذلك'),
                ),
              ),
            ] else
              _buildCatalogPicker(appState),
            const SizedBox(height: 14),
            _label('الكمية', required: true),
            const SizedBox(height: 6),
            _QuantityStepper(
              value: _qty,
              unit: _item?.unit ?? 'قطعة',
              onChanged: (v) => setState(() => _qty = v),
            ),
            if (_item != null && _item!.quantity < _qty) ...[
              const SizedBox(height: 10),
              InfoNote(
                text: _item!.quantity <= 0
                    ? 'هذه القطعة غير متوفرة بالمخزون حاليًا. أرسل الطلب، وأمين المخزون يحوّله لطلب مشتريات.'
                    : 'المتوفر ${ArabicFormat.number(_item!.quantity)} فقط. أرسل الطلب، وأمين المخزون يحوّل الناقص لطلب مشتريات.',
                color: AppColors.warningText,
                icon: Icons.warning_amber_rounded,
              ),
            ],
            if (_item == null && _custom) ...[
              const SizedBox(height: 6),
              CheckboxListTile(
                value: _needsDesign,
                onChanged: (v) => setState(() => _needsDesign = v ?? false),
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.zero,
                title: const Text('تحتاج القطعة تصميمًا قبل توفيرها', style: TextStyle(fontSize: 13)),
                subtitle: const Text('تذهب أولًا للمصمم قبل الصرف', style: TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
              ),
            ],
            const SizedBox(height: 14),
            _label('صور القطعة (اختياري، حتى ٣)'),
            const SizedBox(height: 6),
            _photosRow(),
            const SizedBox(height: 14),
            _label('ملاحظات (اختياري)'),
            const SizedBox(height: 6),
            TextField(
              controller: _notesCtrl,
              minLines: 2,
              maxLines: 4,
              decoration: _decoration(hint: 'مثال: المقاس، رقم القطعة، أو سبب الاستعجال'),
            ),
            const SizedBox(height: 14),
            const InfoNote(
              text: 'يصل الطلب فورًا لجروب الصيانة ولأمين المخزون (واتساب + إشعار داخل التطبيق)، ويصلك إشعار عند الصرف أو التحويل للمشتريات.',
              color: AppColors.inventory,
              icon: Icons.send_outlined,
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              InfoNote(text: _error!, color: const Color(0xFFB3261E), icon: Icons.error_outline),
            ],
            const SizedBox(height: 18),
            _submitting
                ? const Center(child: Padding(padding: EdgeInsets.all(8), child: CircularProgressIndicator(color: AppColors.inventory)))
                : PrimaryButton(
                    label: 'إرسال الطلب',
                    color: AppColors.inventory,
                    icon: Icons.send,
                    onPressed: _canSubmit ? _submit : null,
                  ),
          ],
        ),
      ),
    );
  }

  Widget _buildCatalogPicker(AppState appState) {
    final q = _searchCtrl.text.trim().toLowerCase();
    final all = appState.inventoryItems;
    final matches = q.isEmpty
        ? const <InventoryItem>[]
        : all
            .where((i) => i.name.toLowerCase().contains(q) || (i.category ?? '').toLowerCase().contains(q))
            .take(8)
            .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _searchCtrl,
          decoration: _decoration(hint: 'ابحث باسم القطعة في المخزون', icon: Icons.search),
          onChanged: (_) => setState(() {}),
        ),
        if (!appState.inventoryItemsLoaded && appState.inventoryItemsError == null)
          const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator(strokeWidth: 2))),
        if (appState.inventoryItemsError != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(appState.inventoryItemsError!, style: const TextStyle(fontSize: 12, color: Color(0xFFB3261E))),
          ),
        if (matches.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(top: 8),
            decoration: BoxDecoration(color: AppColors.surface, border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(13)),
            child: Column(
              children: [
                for (int i = 0; i < matches.length; i++) ...[
                  ListTile(
                    dense: true,
                    title: Text(matches[i].name, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                    subtitle: matches[i].category == null ? null : Text(matches[i].category!, style: const TextStyle(fontSize: 11.5)),
                    trailing: _StockPill(item: matches[i]),
                    onTap: () => setState(() {
                      _item = matches[i];
                      _searchCtrl.clear();
                    }),
                  ),
                  if (i != matches.length - 1) const Divider(height: 1, color: AppColors.divider),
                ],
              ],
            ),
          ),
        if (q.isNotEmpty && matches.isEmpty && appState.inventoryItemsLoaded)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('لا توجد قطعة بهذا الاسم في المخزون.', style: TextStyle(fontSize: 12.5, color: AppColors.textMuted)),
          ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 4,
          children: [
            TextButton.icon(
              onPressed: () => setState(() {
                _custom = true;
                if (_customNameCtrl.text.isEmpty) _customNameCtrl.text = _searchCtrl.text.trim();
              }),
              icon: const Icon(Icons.add_circle_outline, size: 16),
              label: const Text('قطعة غير موجودة بالمخزون'),
            ),
            TextButton.icon(
              onPressed: _openCatalog,
              icon: const Icon(Icons.menu_book_outlined, size: 16),
              label: const Text('تصفح كتالوج المكائن'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _label(String text, {bool required = false}) => Row(
        children: [
          Text(text, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          if (required) const Text('  إلزامي', style: TextStyle(fontSize: 11, color: AppColors.warningText)),
        ],
      );
}

InputDecoration _decoration({String? hint, IconData? icon}) => InputDecoration(
      hintText: hint,
      prefixIcon: icon == null ? null : Icon(icon, size: 20, color: AppColors.textMuted),
      filled: true,
      fillColor: AppColors.surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: const BorderSide(color: AppColors.border)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: const BorderSide(color: AppColors.border)),
    );

class _WorkOrderCard extends StatelessWidget {
  final MaintenanceReport report;
  const _WorkOrderCard({required this.report});

  @override
  Widget build(BuildContext context) {
    final where = [report.line, report.equipment].where((s) => s.trim().isNotEmpty).join(' — ');
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: AppColors.surface, border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(14)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: AppColors.maintenance.withOpacity(0.08), borderRadius: BorderRadius.circular(10)),
            child: const Icon(Icons.build_outlined, size: 20, color: AppColors.maintenance),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('مربوط بالبلاغ', style: TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
                const SizedBox(height: 2),
                Text(where.isEmpty ? 'بلاغ #${report.id}' : where, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
                if (report.description.trim().isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(report.description, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SelectedItemCard extends StatelessWidget {
  final InventoryItem item;
  final VoidCallback onClear;
  const _SelectedItemCard({required this.item, required this.onClear});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
      decoration: BoxDecoration(
        color: AppColors.inventory.withOpacity(0.06),
        border: Border.all(color: AppColors.inventory.withOpacity(0.35)),
        borderRadius: BorderRadius.circular(13),
      ),
      child: Row(
        children: [
          const Icon(Icons.inventory_2_outlined, color: AppColors.inventory, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(item.name, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
                if (item.siteName != null) Text(item.siteName!, style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
              ],
            ),
          ),
          _StockPill(item: item),
          IconButton(onPressed: onClear, tooltip: 'تغيير القطعة', icon: const Icon(Icons.close, size: 18)),
        ],
      ),
    );
  }
}

class _StockPill extends StatelessWidget {
  final InventoryItem item;
  const _StockPill({required this.item});

  @override
  Widget build(BuildContext context) {
    final available = item.quantity > 0;
    return StatusPill(
      label: available ? 'متوفر ${ArabicFormat.number(item.quantity)} ${item.unit}' : 'غير متوفر',
      color: available ? AppColors.successText : const Color(0xFFB3261E),
      background: available ? AppColors.successBg : const Color(0x1FB3261E),
    );
  }
}

class _QuantityStepper extends StatelessWidget {
  final int value;
  final String unit;
  final ValueChanged<int> onChanged;
  const _QuantityStepper({required this.value, required this.unit, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(color: AppColors.surface, border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(13)),
      child: Row(
        children: [
          IconButton(onPressed: () => onChanged(value + 1), icon: const Icon(Icons.add)),
          Expanded(
            child: Text('${ArabicFormat.number(value)} $unit', textAlign: TextAlign.center, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
          ),
          IconButton(onPressed: value > 1 ? () => onChanged(value - 1) : null, icon: const Icon(Icons.remove)),
        ],
      ),
    );
  }
}
