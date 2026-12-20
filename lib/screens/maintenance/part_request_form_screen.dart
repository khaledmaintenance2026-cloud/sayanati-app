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
import '../reference/reference_service.dart';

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
  // بيانات القطعة اليدوية (تُعبّأ من الكتالوج أو من الذكاء أو يكتبها الفني).
  final _nameArCtrl = TextEditingController();
  final _nameEnCtrl = TextEditingController();
  final _partNoCtrl = TextEditingController();
  final _makerCtrl = TextEditingController();
  final _modelCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  InventoryItem? _item;
  RefRow? _refPart;
  bool _custom = false;
  int _qty = 1;
  bool _needsDesign = false;
  bool _submitting = false;
  String? _error;

  // كتالوج المكائن (مرجع الصيانة): يُحمَّل بالخلفية، ولو الحساب غير مضاف يبقى البحث في المخزون فقط.
  ReferenceData? _ref;
  String? _refError;
  Map<String, RefRow> _machinesById = const {};

  // التعرّف بالصورة.
  bool _aiEnabled = false;
  bool _aiBusy = false;
  Map<String, dynamic>? _aiSuggestion;
  String? _aiError;

  @override
  void initState() {
    super.initState();
    _item = widget.preselected;
    final appState = context.read<AppState>();
    if (!appState.inventoryItemsLoaded) appState.reloadInventoryItems();
    appState.partAiEnabled().then((v) {
      if (mounted) setState(() => _aiEnabled = v);
    });
    ReferenceService.instance.load().then((d) {
      if (!mounted) return;
      setState(() {
        _ref = d;
        _machinesById = {for (final m in d.machines) '${m['id']}': m};
      });
    }).catchError((e) {
      if (mounted) setState(() => _refError = '$e');
    });
  }

  @override
  void dispose() {
    for (final c in [_searchCtrl, _nameArCtrl, _nameEnCtrl, _partNoCtrl, _makerCtrl, _modelCtrl, _notesCtrl]) {
      c.dispose();
    }
    super.dispose();
  }

  bool get _canSubmit =>
      // خالد 2026-12-20: الإلزامي الوحيد اسم القطعة بالعربي، وكل الباقي اختياري.
      !_submitting && (_item != null || (_custom && _nameArCtrl.text.trim().isNotEmpty));

  String _machineName(RefRow part) {
    final m = _machinesById['${part['machine_id']}'];
    return m == null ? '' : pickRaw(m, 'name');
  }

  InventoryItem? _inventoryByPartNo(String? partNo) {
    final p = (partNo ?? '').trim().toLowerCase();
    if (p.isEmpty) return null;
    for (final i in context.read<AppState>().inventoryItems) {
      if ((i.partNo ?? '').trim().toLowerCase() == p) return i;
    }
    return null;
  }

  void _selectItem(InventoryItem item) => setState(() {
        _item = item;
        _custom = false;
        _searchCtrl.clear();
      });

  /// قطعة من الكتالوج: لو رقمها موجود بالمخزون نختار صنف المخزون، وإلا نعبّئ الاستمارة ببياناتها.
  void _selectRefPart(RefRow part) {
    final inStock = _inventoryByPartNo('${part['part_no'] ?? ''}');
    setState(() {
      _refPart = part;
      _searchCtrl.clear();
      if (inStock != null) {
        _item = inStock;
        _custom = false;
        return;
      }
      _item = null;
      _custom = true;
      _nameArCtrl.text = '${part['name_ar'] ?? ''}'.trim();
      _nameEnCtrl.text = '${part['name_en'] ?? ''}'.trim();
      _partNoCtrl.text = '${part['part_no'] ?? ''}'.trim();
      _makerCtrl.text = '${part['maker'] ?? ''}'.trim();
      _modelCtrl.text = _machineName(part);
    });
  }

  void _clearSelection() => setState(() {
        _item = null;
        _refPart = null;
        _custom = false;
        _aiSuggestion = null;
        for (final c in [_nameArCtrl, _nameEnCtrl, _partNoCtrl, _makerCtrl, _modelCtrl]) {
          c.clear();
        }
      });

  Future<void> _submit() async {
    setState(() {
      _submitting = true;
      _error = null;
    });
    final nameAr = _nameArCtrl.text.trim();
    final nameEn = _nameEnCtrl.text.trim();
    try {
      await context.read<AppState>().createPartRequest(
            itemId: _item?.id,
            itemName: _item == null ? nameAr : null,
            itemNameEn: _item == null ? nameEn : null,
            partNo: _item == null ? _partNoCtrl.text : null,
            maker: _item == null ? _makerCtrl.text : null,
            model: _item == null ? _modelCtrl.text : null,
            refPartId: _refPart?['id']?.toString(),
            quantity: _qty,
            workOrderId: widget.workOrder?.id,
            notes: _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
            needsDesign: _item == null && _needsDesign,
            photos: _photos.map((p) => p.dataUrl).toList(),
            ai: _aiSuggestion == null ? null : {'visualDesc': _aiSuggestion!['visual_desc'] ?? '', 'suggestion': _aiSuggestion},
          );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      setState(() {
        _submitting = false;
        _error = 'تعذّر إرسال الطلب: $e';
      });
    }
  }

  Future<_PickedPhoto?> _readPhoto(ImageSource source, {double maxWidth = 1600, int quality = 80}) async {
    try {
      final picked = await ImagePicker().pickImage(source: source, maxWidth: maxWidth, maxHeight: maxWidth, imageQuality: quality);
      if (picked == null) return null;
      final bytes = await picked.readAsBytes();
      final name = picked.name.toLowerCase();
      final ext = name.endsWith('.png') ? 'png' : name.endsWith('.webp') ? 'webp' : 'jpeg';
      return _PickedPhoto(bytes, 'data:image/$ext;base64,${base64Encode(bytes)}');
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّر إضافة الصورة: $e')));
      return null;
    }
  }

  Future<void> _pickPhoto(ImageSource source) async {
    final p = await _readPhoto(source);
    if (p != null && mounted) setState(() => _photos.add(p));
  }

  Future<ImageSource?> _askSource() => showModalBottomSheet<ImageSource>(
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
                  onTap: () => Navigator.of(ctx).pop(ImageSource.camera),
                ),
                ListTile(
                  leading: const Icon(Icons.photo_library_outlined),
                  title: const Text('اختيار من المعرض'),
                  onTap: () => Navigator.of(ctx).pop(ImageSource.gallery),
                ),
              ],
            ),
          ),
        ),
      );

  Future<void> _photoSourceSheet() async {
    final src = await _askSource();
    if (src != null) await _pickPhoto(src);
  }

  /// الفني يصوّر القطعة، والذكاء يقترح الاسم (عربي/إنجليزي) والرقم والشركة والموديل،
  /// ويطابقها مع المخزون أو الكتالوج إن وُجدت. الفني يراجع ويعدّل قبل الإرسال،
  /// وتأكيده يُحفظ مثالًا يتعلم منه الذكاء في المرات القادمة.
  Future<void> _identifyFromPhoto() async {
    final src = await _askSource();
    if (src == null) return;
    // صورة أصغر (٧٦٨ بكسل) للتعرف: أسرع بكثير على الذكاء المحلي وتكفي لقراءة الأرقام.
    final photo = await _readPhoto(src, maxWidth: 768, quality: 75);
    if (photo == null || !mounted) return;
    setState(() {
      if (_photos.length < _kMaxPhotos) _photos.insert(0, photo);
      _aiBusy = true;
      _aiError = null;
    });
    final appState = context.read<AppState>();
    final refParts = (_ref?.parts ?? const <RefRow>[])
        .take(1500)
        .map((p) => {
              'id': p['id'],
              'name_ar': p['name_ar'],
              'name_en': p['name_en'],
              'part_no': p['part_no'],
              'maker': p['maker'],
              'machine': _machineName(p),
            })
        .toList();
    try {
      final s = await appState.identifyPartByPhoto(photo.dataUrl, refParts: refParts);
      if (!mounted) return;
      if (s['is_part'] == false) {
        setState(() {
          _aiBusy = false;
          _aiError = 'الصورة لا تبدو قطعة غيار واضحة. صوّر القطعة من قريب وبإضاءة جيدة.';
        });
        return;
      }
      String v(String k) => '${s[k] ?? ''}'.trim();
      final itemId = v('inventory_item_id');
      InventoryItem? item;
      for (final i in appState.inventoryItems) {
        if (i.id == itemId) item = i;
      }
      item ??= _inventoryByPartNo(v('part_no'));
      RefRow? ref;
      final refId = v('ref_part_id');
      if (refId.isNotEmpty) {
        for (final p in _ref?.parts ?? const <RefRow>[]) {
          if ('${p['id']}' == refId) ref = p;
        }
      }
      setState(() {
        _aiBusy = false;
        _aiSuggestion = s;
        _refPart = ref;
        _nameArCtrl.text = v('name_ar');
        _nameEnCtrl.text = v('name_en');
        _partNoCtrl.text = v('part_no');
        _makerCtrl.text = v('maker');
        _modelCtrl.text = v('model');
        if (item != null) {
          _item = item;
          _custom = false;
        } else {
          _item = null;
          _custom = true;
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _aiBusy = false;
          _aiError = '$e'.replaceFirst('Exception: ', '');
        });
      }
    }
  }

  Future<void> _browseAll() async {
    final picked = await Navigator.of(context).push<_BrowsePick>(
      MaterialPageRoute(builder: (_) => _BrowsePartsScreen(items: context.read<AppState>().inventoryItems, ref: _ref, refError: _refError)),
    );
    if (picked == null) return;
    if (picked.item != null) _selectItem(picked.item!);
    if (picked.ref != null) _selectRefPart(picked.ref!);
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
            if (_aiBusy)
              const InfoNote(text: 'جارٍ التعرّف على القطعة من الصورة… قد يأخذ حتى دقيقتين (أو أكثر لو فيه صور قبلك)، وتقدر تكمل باقي الاستمارة.', color: AppColors.inventory, icon: Icons.auto_awesome)
            else if (_aiError != null)
              InfoNote(text: _aiError!, color: const Color(0xFFB3261E), icon: Icons.error_outline),
            if (_aiBusy || _aiError != null) const SizedBox(height: 8),
            if (_aiSuggestion != null && !_aiBusy) ...[
              _AiResultCard(suggestion: _aiSuggestion!),
              const SizedBox(height: 8),
            ],
            if (_item != null)
              _SelectedItemCard(item: _item!, onClear: _clearSelection)
            else if (_custom)
              _buildManualFields()
            else
              _buildPicker(appState),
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
              decoration: _decoration(hint: 'مثال: المقاس أو سبب الاستعجال'),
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

  /// طرق اختيار القطعة: بحث موحّد، تصفح القائمة، التعرّف بالصورة، كتابة يدوية، فتح الكتالوج.
  Widget _buildPicker(AppState appState) {
    final words = searchWords(_searchCtrl.text);
    final inv = words.isEmpty
        ? const <InventoryItem>[]
        : appState.inventoryItems.where((i) {
            final t = normalize(i.searchText);
            return words.every(t.contains);
          }).take(8).toList();
    final refs = words.isEmpty ? const <RefRow>[] : (_ref?.parts ?? const <RefRow>[]).where((r) => matches(r, words)).take(8).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_aiEnabled) ...[
          OutlinedButton.icon(
            onPressed: _aiBusy ? null : _identifyFromPhoto,
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.inventory,
              side: BorderSide(color: AppColors.inventory.withOpacity(0.5)),
              padding: const EdgeInsets.symmetric(vertical: 13),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
            ),
            icon: const Icon(Icons.auto_awesome, size: 18),
            label: const Text('صوّر القطعة والذكاء يتعرّف عليها', style: TextStyle(fontWeight: FontWeight.w600)),
          ),
          if (appState.partAiProvider == 'local') ...[
            const SizedBox(height: 8),
            const InfoNote(
              text: 'تنبيه: التحليل بالصورة ياخذ من نص دقيقة إلى دقيقتين، والصور تتحلل وحدة بعد الثانية لو أكثر من فني أرسل بنفس الوقت. '
                  'دقة أرقام القطع أقل، فراجع الاسم والرقم المقترح قبل إرسال الطلب.',
              color: AppColors.warningText,
              icon: Icons.info_outline,
            ),
          ],
          const SizedBox(height: 10),
        ],
        TextField(
          controller: _searchCtrl,
          decoration: _decoration(hint: 'ابحث بالعربي أو English أو رقم القطعة', icon: Icons.search),
          onChanged: (_) => setState(() {}),
        ),
        if (!appState.inventoryItemsLoaded && appState.inventoryItemsError == null)
          const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator(strokeWidth: 2))),
        if (appState.inventoryItemsError != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(appState.inventoryItemsError!, style: const TextStyle(fontSize: 12, color: Color(0xFFB3261E))),
          ),
        if (inv.isNotEmpty || refs.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(top: 8),
            decoration: BoxDecoration(color: AppColors.surface, border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(13)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (inv.isNotEmpty) const _SectionHeader(text: 'من المخزون', icon: Icons.inventory_2_outlined),
                for (final i in inv) _InventoryTile(item: i, onTap: () => _selectItem(i)),
                if (refs.isNotEmpty) const _SectionHeader(text: 'من كتالوج المكائن', icon: Icons.menu_book_outlined),
                for (final r in refs) _RefPartTile(part: r, machine: _machineName(r), inStock: _inventoryByPartNo('${r['part_no'] ?? ''}'), onTap: () => _selectRefPart(r)),
              ],
            ),
          ),
        if (words.isNotEmpty && inv.isEmpty && refs.isEmpty && appState.inventoryItemsLoaded)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('لا توجد قطعة بهذا الاسم في المخزون أو الكتالوج. جرّب «تصفح كل القطع» أو اكتبها يدويًا.',
                style: TextStyle(fontSize: 12.5, color: AppColors.textMuted)),
          ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 4,
          children: [
            TextButton.icon(
              onPressed: _browseAll,
              icon: const Icon(Icons.list_alt_outlined, size: 16),
              label: const Text('تصفح كل القطع'),
            ),
            TextButton.icon(
              onPressed: () => setState(() {
                _custom = true;
                if (_nameArCtrl.text.isEmpty) {
                  final q = _searchCtrl.text.trim();
                  (hasArabic(q) || q.isEmpty ? _nameArCtrl : _nameEnCtrl).text = q;
                }
              }),
              icon: const Icon(Icons.add_circle_outline, size: 16),
              label: const Text('قطعة غير موجودة'),
            ),
            TextButton.icon(
              onPressed: _openCatalog,
              icon: const Icon(Icons.open_in_new, size: 16),
              label: const Text('فتح كتالوج المرجع'),
            ),
          ],
        ),
        if (_refError != null)
          const Text('بحث الكتالوج غير متاح لحسابك، والبحث يشمل المخزون فقط.', style: TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
      ],
    );
  }

  /// قطعة غير موجودة بالمخزون: اسم عربي + إنجليزي + رقم + شركة + موديل.
  Widget _buildManualFields() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: AppColors.surface, border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(13)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _refPart != null
                      ? 'من كتالوج المكائن (غير موجودة بالمخزون)'
                      : _aiSuggestion != null
                          ? 'اقتراح الذكاء: راجع البيانات وعدّلها'
                          : 'قطعة غير موجودة بالمخزون',
                  style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
              ),
              TextButton(onPressed: _clearSelection, child: const Text('ابحث من جديد')),
            ],
          ),
          TextField(
            controller: _nameArCtrl,
            decoration: _decoration(hint: 'اسم القطعة بالعربي (إلزامي)', icon: Icons.edit_outlined),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _nameEnCtrl,
            textDirection: TextDirection.ltr,
            decoration: _decoration(hint: 'الاسم بالإنجليزي (اختياري) Part name'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: TextField(controller: _partNoCtrl, textDirection: TextDirection.ltr, decoration: _decoration(hint: 'رقم القطعة (اختياري)'))),
              const SizedBox(width: 8),
              Expanded(child: TextField(controller: _makerCtrl, decoration: _decoration(hint: 'الشركة المصنعة (اختياري)'))),
            ],
          ),
          const SizedBox(height: 8),
          TextField(controller: _modelCtrl, decoration: _decoration(hint: 'الموديل أو المكينة (اختياري)')),
        ],
      ),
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
                if (_codeLine([item.nameEn, item.partNo == null ? null : '#${item.partNo}', item.siteName]).isNotEmpty)
                  Text(_codeLine([item.nameEn, item.partNo == null ? null : '#${item.partNo}', item.siteName]), style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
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

class _SectionHeader extends StatelessWidget {
  final String text;
  final IconData icon;
  const _SectionHeader({required this.text, required this.icon});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 6),
        color: AppColors.background,
        child: Row(
          children: [
            Icon(icon, size: 15, color: AppColors.textMuted),
            const SizedBox(width: 6),
            Text(text, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppColors.textMuted)),
          ],
        ),
      );
}

String _codeLine(List<String?> parts) => parts.where((s) => s != null && s.trim().isNotEmpty).join(' · ');

class _InventoryTile extends StatelessWidget {
  final InventoryItem item;
  final VoidCallback onTap;
  const _InventoryTile({required this.item, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final sub = _codeLine([item.nameEn, item.partNo == null ? null : '#${item.partNo}', item.category]);
    return ListTile(
      dense: true,
      title: Text(item.name, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
      subtitle: sub.isEmpty ? null : Text(sub, style: const TextStyle(fontSize: 11.5)),
      trailing: _StockPill(item: item),
      onTap: onTap,
    );
  }
}

class _RefPartTile extends StatelessWidget {
  final RefRow part;
  final String machine;
  final InventoryItem? inStock;
  final VoidCallback onTap;
  const _RefPartTile({required this.part, required this.machine, required this.inStock, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final ar = '${part['name_ar'] ?? ''}'.trim();
    final en = '${part['name_en'] ?? ''}'.trim();
    final no = '${part['part_no'] ?? ''}'.trim();
    final sub = _codeLine([if (ar.isNotEmpty) en, no.isEmpty ? null : '#$no', machine]);
    return ListTile(
      dense: true,
      title: Text(ar.isNotEmpty ? ar : en, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
      subtitle: sub.isEmpty ? null : Text(sub, style: const TextStyle(fontSize: 11.5)),
      trailing: inStock != null
          ? _StockPill(item: inStock!)
          : const StatusPill(label: 'كتالوج', color: AppColors.maintenance, background: Color(0x142B3487)),
      onTap: onTap,
    );
  }
}

class _AiResultCard extends StatelessWidget {
  final Map<String, dynamic> suggestion;
  const _AiResultCard({required this.suggestion});

  @override
  Widget build(BuildContext context) {
    String v(String k) => '${suggestion[k] ?? ''}'.trim();
    final conf = v('confidence');
    final confLabel = conf == 'high' ? 'ثقة عالية' : conf == 'medium' ? 'ثقة متوسطة' : 'ثقة منخفضة: تأكد بنفسك';
    final confColor = conf == 'high' ? AppColors.successText : conf == 'medium' ? AppColors.warningText : const Color(0xFFB3261E);
    final details = _codeLine([v('specs'), v('notes')]);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.inventory.withOpacity(0.05),
        border: Border.all(color: AppColors.inventory.withOpacity(0.3)),
        borderRadius: BorderRadius.circular(13),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.auto_awesome, size: 16, color: AppColors.inventory),
              const SizedBox(width: 6),
              const Expanded(child: Text('تعرّف الذكاء على القطعة', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: AppColors.inventory))),
              StatusPill(label: confLabel, color: confColor, background: confColor.withOpacity(0.1)),
            ],
          ),
          if (details.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(details, style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
          ],
          const SizedBox(height: 6),
          const Text('راجع الاسم والرقم قبل الإرسال. تأكيدك يُحفظ ليتعلم منه الذكاء في المرات القادمة.',
              style: TextStyle(fontSize: 11, color: AppColors.textMuted)),
        ],
      ),
    );
  }
}

/// اختيار من شاشة التصفح: صنف مخزون أو قطعة كتالوج.
class _BrowsePick {
  final InventoryItem? item;
  final RefRow? ref;
  const _BrowsePick({this.item, this.ref});
}

/// «تصفح كل القطع»: المخزون مجمّع بالفئة، والكتالوج مجمّع بالمكينة، مع فلتر بحث.
class _BrowsePartsScreen extends StatefulWidget {
  final List<InventoryItem> items;
  final ReferenceData? ref;
  final String? refError;
  const _BrowsePartsScreen({required this.items, required this.ref, required this.refError});

  @override
  State<_BrowsePartsScreen> createState() => _BrowsePartsScreenState();
}

class _BrowsePartsScreenState extends State<_BrowsePartsScreen> {
  final _filter = TextEditingController();

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final words = searchWords(_filter.text);
    final invGroups = <String, List<InventoryItem>>{};
    for (final i in widget.items) {
      if (words.isNotEmpty && !words.every(normalize(i.searchText).contains)) continue;
      final c = (i.category ?? '').trim().isEmpty ? 'غير مصنّف' : i.category!.trim();
      invGroups.putIfAbsent(c, () => []).add(i);
    }
    final machines = {for (final m in widget.ref?.machines ?? const <RefRow>[]) '${m['id']}': m};
    final refGroups = <String, List<RefRow>>{};
    for (final p in widget.ref?.parts ?? const <RefRow>[]) {
      if (!matches(p, words)) continue;
      final m = machines['${p['machine_id']}'];
      final name = m == null ? 'قطع عامة' : pickRaw(m, 'name');
      refGroups.putIfAbsent(name, () => []).add(p);
    }
    final invKeys = invGroups.keys.toList()..sort();
    final refKeys = refGroups.keys.toList()..sort();
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          title: const Text('تصفح كل القطع'),
          centerTitle: true,
          bottom: const TabBar(tabs: [Tab(text: 'المخزون'), Tab(text: 'كتالوج المكائن')]),
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
              child: TextField(
                controller: _filter,
                decoration: _decoration(hint: 'فلترة بالعربي أو English أو رقم القطعة', icon: Icons.filter_list),
                onChanged: (_) => setState(() {}),
              ),
            ),
            Expanded(
              child: TabBarView(
                children: [
                  invKeys.isEmpty
                      ? const Center(child: Text('لا توجد أصناف', style: TextStyle(color: AppColors.textMuted)))
                      : ListView(
                          children: [
                            for (final k in invKeys)
                              ExpansionTile(
                                initiallyExpanded: words.isNotEmpty || invKeys.length == 1,
                                title: Text('$k (${ArabicFormat.number(invGroups[k]!.length)})', style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                                children: [
                                  for (final i in invGroups[k]!)
                                    _InventoryTile(item: i, onTap: () => Navigator.of(context).pop(_BrowsePick(item: i))),
                                ],
                              ),
                          ],
                        ),
                  widget.ref == null
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(widget.refError ?? 'جارٍ تحميل الكتالوج…', textAlign: TextAlign.center, style: const TextStyle(color: AppColors.textMuted)),
                          ),
                        )
                      : refKeys.isEmpty
                          ? const Center(child: Text('لا توجد قطع', style: TextStyle(color: AppColors.textMuted)))
                          : ListView(
                              children: [
                                for (final k in refKeys)
                                  ExpansionTile(
                                    initiallyExpanded: words.isNotEmpty || refKeys.length == 1,
                                    title: Text('$k (${ArabicFormat.number(refGroups[k]!.length)})', style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                                    children: [
                                      for (final p in refGroups[k]!)
                                        _RefPartTile(part: p, machine: '', inStock: null, onTap: () => Navigator.of(context).pop(_BrowsePick(ref: p))),
                                    ],
                                  ),
                              ],
                            ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
