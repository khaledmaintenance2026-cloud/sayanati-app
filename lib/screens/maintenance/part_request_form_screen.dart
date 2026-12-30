import 'dart:convert';
import 'dart:math';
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
import '../../widgets/part_thumb.dart';
import '../reference/reference_service.dart';
import 'stock_issue_picker_screen.dart' show IssueStepper;

/// استمارة «طلب قطع من المخزون» (طلب خالد 2026-12-17، وسلة الطلبات 2026-12-30: عدة قطع
/// لنفس الشخص بإرسال واحد، ولكل قطعة كميتها): تُفتح من زر طلب قطعة
/// في شاشة إغلاق البلاغ ومن تبويب المخزون، بدل صفحة الكتالوج الخارجية.
/// الطلب يصل فورًا لأمين المخزون برسالة واحدة (واتساب + إشعار)، مربوطًا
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
const int _kMaxLines = 30;
const int _kMaxQty = 9999;
// السيرفر يقبل ١٢ ميجابايت للطلب كله، فنوقف إضافة الصور قبلها.
const int _kMaxPhotoBytes = 11 * 1024 * 1024;

/// قطعة في السلة: صنف من المخزون، أو قطعة غير مسجلة ببياناتها.
class _CartLine {
  final InventoryItem? item;
  final Map<String, dynamic> details;
  final String name;
  final bool needsDesign;
  final List<_PickedPhoto> photos;
  int qty;
  _CartLine({this.item, required this.name, this.details = const {}, this.needsDesign = false, this.photos = const [], this.qty = 1});

  Map<String, dynamic> toBody() => {
        if (item != null) 'itemId': item!.id else 'itemName': name,
        ...details,
        'quantity': qty,
        'needsDesign': needsDesign,
        if (photos.isNotEmpty) 'photos': photos.map((p) => p.dataUrl).toList(),
      };
}

class _PartRequestFormScreenState extends State<PartRequestFormScreen> {
  final List<_CartLine> _cart = [];
  // رقم ثابت لهذه السلة: لو أُعيد الإرسال بعد انقطاع الشبكة لا تتكرر الطلبات.
  final _clientRef = '${DateTime.now().microsecondsSinceEpoch}-${Random().nextInt(1 << 30)}';
  // القطعة قيد التعبئة (يدوية، من الكتالوج، أو من اقتراح الذكاء) قبل دخولها السلة.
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
    if (widget.preselected != null) _cart.add(_CartLine(item: widget.preselected, name: widget.preselected!.name));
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

  /// في الاستمارة قطعة مكتملة لم تدخل السلة بعد. الإلزامي الوحيد اسم القطعة (خالد 2026-12-20).
  bool get _editing => _item != null || _custom;
  bool get _draftReady => _item != null || (_custom && _nameArCtrl.text.trim().isNotEmpty);
  // قطعة بدأ تعبئتها بلا اسم توقف الإرسال، حتى لا تضيع دون أن ينتبه.
  bool get _canSubmit => !_submitting && !_aiBusy && (_editing ? _draftReady : _cart.isNotEmpty);
  int get _total => _cart.length + (_draftReady ? 1 : 0);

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

  int _qtyInCart(String itemId) => _cart.where((l) => l.item?.id == itemId).fold(0, (n, l) => n + l.qty);

  /// كمية صنف المخزون في السلة: ٠ يحذفه، وصنف موجود تتغير كميته بدل سطر ثانٍ.
  void _setItemQty(InventoryItem item, int qty) => setState(() {
        final i = _cart.indexWhere((l) => l.item?.id == item.id);
        if (i < 0) {
          if (qty > 0 && _cart.length < _kMaxLines) _cart.add(_CartLine(item: item, name: item.name, qty: qty));
        } else if (qty <= 0) {
          _cart.removeAt(i);
        } else {
          _cart[i].qty = min(qty, _kMaxQty);
        }
      });

  void _selectItem(InventoryItem item) {
    _setItemQty(item, _qtyInCart(item.id) + 1);
    setState(_searchCtrl.clear);
  }

  /// ينقل القطعة قيد التعبئة إلى السلة ويفرّغ الاستمارة لقطعة جديدة.
  void _addDraft() {
    final item = _item;
    String? t(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();
    final ai = _aiSuggestion == null ? null : {'visualDesc': _aiSuggestion!['visual_desc'] ?? '', 'suggestion': _aiSuggestion};
    final refId = _refPart?['id']?.toString();
    final line = _CartLine(
      item: item,
      name: item?.name ?? _nameArCtrl.text.trim(),
      qty: _qty + (item == null ? 0 : _qtyInCart(item.id)),
      needsDesign: item == null && _needsDesign,
      photos: List.of(_photos),
      details: {
        if (item == null && t(_nameEnCtrl) != null) 'itemNameEn': t(_nameEnCtrl),
        if (item == null && t(_partNoCtrl) != null) 'partNo': t(_partNoCtrl),
        if (item == null && t(_makerCtrl) != null) 'maker': t(_makerCtrl),
        if (item == null && t(_modelCtrl) != null) 'model': t(_modelCtrl),
        if (refId != null) 'refPartId': refId,
        if (ai != null) 'ai': ai,
      },
    );
    setState(() {
      if (item != null) _cart.removeWhere((l) => l.item?.id == item.id);
      _cart.add(line);
    });
    _clearSelection();
  }

  /// قطعة من الكتالوج: لو رقمها موجود بالمخزون نختار صنف المخزون، وإلا نعبّئ الاستمارة ببياناتها.
  void _selectRefPart(RefRow part) {
    final inStock = _inventoryByPartNo('${part['part_no'] ?? ''}');
    if (inStock != null) return _selectItem(inStock);
    setState(() {
      _refPart = part;
      _searchCtrl.clear();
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
        _aiError = null;
        _qty = 1;
        _needsDesign = false;
        _photos.clear();
        for (final c in [_nameArCtrl, _nameEnCtrl, _partNoCtrl, _makerCtrl, _modelCtrl]) {
          c.clear();
        }
      });

  Future<void> _submit() async {
    if (_draftReady) _addDraft();
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await context.read<AppState>().createPartBasket(
            clientRef: _clientRef,
            workOrderId: widget.workOrder?.id,
            notes: _notesCtrl.text,
            lines: [for (final l in _cart) l.toBody()],
          );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = 'تعذّر إرسال الطلب: ${'$e'.replaceFirst('Exception: ', '')}';
      });
    }
  }

  /// الرجوع بسلة فيها قطع يمسحها، فنسأل أولًا.
  Future<void> _confirmLeave() async {
    final leave = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('ترك السلة؟', style: TextStyle(fontSize: 16)),
        content: const Text('فيها قطع لم تُرسل، وستُمسح.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('اترك السلة')),
          FilledButton(style: FilledButton.styleFrom(backgroundColor: AppColors.inventory), onPressed: () => Navigator.of(ctx).pop(false), child: const Text('أكمل الطلب')),
        ],
      ),
    );
    if (leave == true && mounted) Navigator.of(context).pop();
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
    if (p == null || !mounted) return;
    final used = [..._photos, for (final l in _cart) ...l.photos].fold<int>(0, (n, x) => n + x.dataUrl.length);
    if (used + p.dataUrl.length > _kMaxPhotoBytes) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('صور السلة وصلت الحد. أرسلها ثم ابدأ سلة جديدة')));
      return;
    }
    setState(() => _photos.add(p));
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
    final picked = await Navigator.of(context).push<RefRow>(
      MaterialPageRoute(
        builder: (_) => _BrowsePartsScreen(
          items: context.read<AppState>().inventoryItems,
          ref: _ref,
          refError: _refError,
          qtyOf: _qtyInCart,
          onQty: _setItemQty,
          count: () => _cart.length,
        ),
      ),
    );
    if (picked != null && mounted) _selectRefPart(picked);
  }

  Widget _cartBox() => Container(
        decoration: BoxDecoration(color: AppColors.surface, border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(13)),
        child: Column(
          children: [
            for (final l in _cart) ...[
              if (l != _cart.first) const Divider(height: 1, color: AppColors.divider),
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(10, 6, 4, 6),
                child: Row(
                  children: [
                    if (l.photos.isNotEmpty)
                      ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.memory(l.photos.first.bytes, width: 48, height: 48, fit: BoxFit.cover))
                    else
                      PartThumb(urls: l.item?.allPhotos ?? const [], size: 48),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(l.name, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                          Text(
                            l.item == null
                                ? (l.needsDesign ? 'غير مسجلة، تحتاج تصميمًا' : 'غير مسجلة بالمخزون')
                                : l.item!.quantity <= 0
                                    ? 'غير متوفر، يُحوّل للمشتريات'
                                    : 'المتوفر ${ArabicFormat.number(l.item!.quantity)} ${l.item!.unit}',
                            style: TextStyle(fontSize: 12, color: l.item == null || l.item!.quantity >= l.qty ? AppColors.textMuted : AppColors.warningText),
                          ),
                        ],
                      ),
                    ),
                    IssueStepper(
                      value: l.qty,
                      max: _kMaxQty,
                      showMax: false,
                      onChanged: (v) => setState(() => v <= 0 ? _cart.remove(l) : l.qty = v),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      );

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
    return PopScope(
      canPop: _total == 0 || _submitting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmLeave();
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(title: const Text('طلب قطع من المخزون'), centerTitle: true),
        body: SafeArea(
          child: AbsorbPointer(
            absorbing: _submitting,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              children: [
                if (wo != null) ...[_WorkOrderCard(report: wo), const SizedBox(height: 16)],
                if (_cart.isNotEmpty) ...[
                  _label('سلة الطلبات (${ArabicFormat.number(_cart.length)})'),
                  const SizedBox(height: 6),
                  _cartBox(),
                  const SizedBox(height: 16),
                ],
                _label(_cart.isEmpty ? 'القطعة' : 'أضف قطعة أخرى', required: _cart.isEmpty),
                const SizedBox(height: 6),
                if (_aiBusy)
                  const InfoNote(text: 'جارٍ التعرّف على القطعة من الصورة… قد يأخذ حتى دقيقتين (أو أكثر لو فيه صور قبلك).', color: AppColors.inventory, icon: Icons.auto_awesome)
                else if (_aiError != null)
                  InfoNote(text: _aiError!, color: const Color(0xFFB3261E), icon: Icons.error_outline),
                if (_aiBusy || _aiError != null) const SizedBox(height: 8),
                if (_aiSuggestion != null && !_aiBusy) ...[
                  _AiResultCard(suggestion: _aiSuggestion!),
                  const SizedBox(height: 8),
                ],
                if (_editing) ..._draftFields() else if (_cart.length < _kMaxLines) _buildPicker(appState) else const Text('وصلت السلة للحد الأقصى، أرسلها ثم ابدأ سلة جديدة.'),
                const SizedBox(height: 14),
                _label('ملاحظات على الطلب كله (اختياري)'),
                const SizedBox(height: 6),
                TextField(
                  controller: _notesCtrl,
                  minLines: 2,
                  maxLines: 4,
                  decoration: _decoration(hint: 'مثال: المقاس أو سبب الاستعجال'),
                ),
              ],
            ),
          ),
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 12 + MediaQuery.of(context).viewInsets.bottom),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_error != null) ...[
                  InfoNote(text: _error!, color: const Color(0xFFB3261E), icon: Icons.error_outline),
                  const SizedBox(height: 8),
                ],
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: AppColors.inventory, minimumSize: const Size.fromHeight(50)),
                  onPressed: _canSubmit ? _submit : null,
                  icon: _submitting ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.4, color: AppColors.inventory)) : const Icon(Icons.send, size: 18),
                  label: Text(_editing && !_draftReady ? 'اكتب اسم القطعة أولًا' : _total == 0 ? 'أضف قطعة أولًا' : 'إرسال الطلب (${ArabicFormat.number(_total)})'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// القطعة قيد التعبئة: بياناتها وكميتها وصورها، ثم «أضف للسلة».
  List<Widget> _draftFields() => [
        if (_item != null) _SelectedItemCard(item: _item!, onClear: _clearSelection) else _buildManualFields(),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(child: _label('الكمية')),
            IssueStepper(value: _qty, max: _kMaxQty, showMax: false, onChanged: (v) => setState(() => _qty = v < 1 ? 1 : v)),
          ],
        ),
        if (_item == null)
          CheckboxListTile(
            value: _needsDesign,
            onChanged: (v) => setState(() => _needsDesign = v ?? false),
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: EdgeInsets.zero,
            title: const Text('تحتاج القطعة تصميمًا قبل توفيرها', style: TextStyle(fontSize: 13)),
            subtitle: const Text('تذهب أولًا للمصمم قبل الصرف', style: TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
          ),
        const SizedBox(height: 8),
        _label('صور القطعة (اختياري، حتى ٣)'),
        const SizedBox(height: 6),
        _photosRow(),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: _draftReady && _cart.length < _kMaxLines ? _addDraft : null,
          style: OutlinedButton.styleFrom(foregroundColor: AppColors.inventory, minimumSize: const Size.fromHeight(48), side: BorderSide(color: AppColors.inventory.withOpacity(0.5))),
          icon: const Icon(Icons.add_shopping_cart, size: 18),
          label: const Text('أضف للسلة'),
        ),
      ];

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
  final VoidCallback? onTap;

  /// null = يظهر الرصيد فقط والضغط يضيف القطعة.
  final Widget? stepper;
  const _InventoryTile({required this.item, this.onTap, this.stepper});

  @override
  Widget build(BuildContext context) {
    final stock = item.quantity > 0 ? 'المتوفر ${ArabicFormat.number(item.quantity)} ${item.unit}' : 'غير متوفر';
    final sub = _codeLine([if (stepper != null) stock, if (stepper == null) item.nameEn, item.partNo == null ? null : '#${item.partNo}', if (stepper == null) item.category]);
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsetsDirectional.only(start: 12, end: 6),
      horizontalTitleGap: 10,
      leading: PartThumb(urls: item.allPhotos, size: 44),
      title: Text(item.name, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
      subtitle: sub.isEmpty ? null : Text(sub, style: const TextStyle(fontSize: 11.5)),
      trailing: stepper ?? _StockPill(item: item),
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

/// «تصفح كل القطع»: المخزون مجمّع بالفئة، والكتالوج مجمّع بالمكينة، مع فلتر بحث.
/// أصناف المخزون تدخل السلة هنا مباشرة بكمياتها، وقطعة الكتالوج ترجع للاستمارة.
class _BrowsePartsScreen extends StatefulWidget {
  final List<InventoryItem> items;
  final ReferenceData? ref;
  final String? refError;
  final int Function(String itemId) qtyOf;
  final void Function(InventoryItem item, int qty) onQty;
  final int Function() count;
  const _BrowsePartsScreen({required this.items, required this.ref, required this.refError, required this.qtyOf, required this.onQty, required this.count});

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
                                key: ValueKey('$k${words.isNotEmpty}'), // يُعاد فتحه عند بدء البحث
                                initiallyExpanded: words.isNotEmpty || invKeys.length == 1,
                                title: Text('$k (${ArabicFormat.number(invGroups[k]!.length)})', style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                                children: [
                                  for (final i in invGroups[k]!)
                                    _InventoryTile(
                                      item: i,
                                      stepper: IssueStepper(value: widget.qtyOf(i.id), max: _kMaxQty, showMax: false, onChanged: (v) => setState(() => widget.onQty(i, v))),
                                    ),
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
                                    key: ValueKey('$k${words.isNotEmpty}'), // يُعاد فتحه عند بدء البحث
                                initiallyExpanded: words.isNotEmpty || refKeys.length == 1,
                                    title: Text('$k (${ArabicFormat.number(refGroups[k]!.length)})', style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                                    children: [
                                      for (final p in refGroups[k]!)
                                        _RefPartTile(part: p, machine: '', inStock: null, onTap: () => Navigator.of(context).pop(p)),
                                    ],
                                  ),
                              ],
                            ),
                ],
              ),
            ),
          ],
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppColors.inventory, minimumSize: const Size.fromHeight(50)),
              onPressed: () => Navigator.of(context).pop(),
              child: Text(widget.count() == 0 ? 'تم' : 'تم، في السلة ${ArabicFormat.number(widget.count())}'),
            ),
          ),
        ),
      ),
    );
  }
}
