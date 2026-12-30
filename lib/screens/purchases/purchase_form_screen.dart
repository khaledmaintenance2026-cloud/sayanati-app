import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../services/api_client.dart';
import '../../theme/app_theme.dart';
import 'purchases_service.dart';
import 'purchases_strings.dart';

const Color _accent = Color(0xFFB5541C);

/// نموذج «مهمة مشتريات» — إنشاء طلب جديد أو تعديل طلب قائم ([existing]).
/// يفتحه مسؤول الصيانة من زر المهام في لوحة الصيانة أو من لوحة المشتريات. الصورة إلزامية
/// (١ إلى ٣)، والحالة الأولى «مشتريات مطلوبة» افتراضيًا.
class PurchaseFormScreen extends StatefulWidget {
  final PurchaseRequest? existing;
  final String? workOrderId;
  const PurchaseFormScreen({super.key, this.existing, this.workOrderId});

  @override
  State<PurchaseFormScreen> createState() => _PurchaseFormScreenState();
}

class _NewPhoto {
  final Uint8List bytes;
  final String dataUrl;
  _NewPhoto(this.bytes, this.dataUrl);
}

class _PurchaseFormScreenState extends State<PurchaseFormScreen> {
  final _service = PurchasesService.instance;
  PurchasesMeta? _meta;
  String? _loadError;
  bool _saving = false;

  late final TextEditingController _title;
  late final TextEditingController _desc;
  late final TextEditingController _qty;
  late final TextEditingController _unit;
  late final TextEditingController _equipment;
  late final TextEditingController _cost;
  late final TextEditingController _po;
  final _supplierName = TextEditingController();

  String _priority = 'normal';
  String _status = 'requested';
  /// نوع الطلب (إلزامي، طلب خالد 2026-12-16): consumable | machine_part.
  String? _kind;
  /// المكينة المختارة من القائمة (null = اسم جديد يُضاف للقائمة على السيرفر).
  String? _machineId;
  final _machineFocus = FocusNode();
  String? _workOrderId;
  String? _inventoryItemId;
  /// المكلّف بالشراء (اختياري).
  String? _assignee;
  String? _supplierId;
  bool _newSupplier = false;
  DateTime? _neededBy;
  DateTime? _expected;

  final List<String> _keptPhotos = []; // مسارات موجودة (تعديل)
  final List<String> _removedPhotos = [];
  final List<_NewPhoto> _newPhotos = [];

  bool get _isEdit => widget.existing != null;
  int get _photoCount => _keptPhotos.length + _newPhotos.length;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _title = TextEditingController(text: e?.title ?? '');
    _desc = TextEditingController(text: e?.description ?? '');
    _qty = TextEditingController(
        text: e == null ? '1' : (e.quantity == e.quantity.roundToDouble() ? e.quantity.toInt().toString() : e.quantity.toString()));
    _unit = TextEditingController(text: e?.unit ?? tr('unit_default'));
    _equipment = TextEditingController(text: e?.equipmentName ?? '');
    _cost = TextEditingController(text: e?.cost?.toString() ?? '');
    _po = TextEditingController(text: e?.poNumber ?? '');
    _priority = e?.priority ?? 'normal';
    _status = e?.status ?? 'requested';
    _kind = e?.itemKind;
    _machineId = e?.equipmentId;
    _workOrderId = e?.workOrderId ?? widget.workOrderId;
    _inventoryItemId = e?.inventoryItemId;
    _assignee = e?.assignedToUser;
    _supplierId = e?.supplierId;
    _neededBy = e?.neededBy;
    _expected = e?.expectedArrival;
    if (e != null) _keptPhotos.addAll(e.photos);
    _loadMeta();
  }

  Future<void> _loadMeta() async {
    try {
      final m = await _service.fetchMeta();
      if (!mounted) return;
      setState(() {
        _meta = m;
        if (_workOrderId != null && _equipment.text.isEmpty) _equipment.text = m.workOrderEquipment[_workOrderId] ?? '';
      });
    } catch (e) {
      if (mounted) setState(() => _loadError = e.toString());
    }
  }

  @override
  void dispose() {
    for (final c in [_title, _desc, _qty, _unit, _equipment, _cost, _po, _supplierName]) {
      c.dispose();
    }
    _machineFocus.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto(ImageSource source) async {
    try {
      final picked = await ImagePicker().pickImage(source: source, maxWidth: 1600, imageQuality: 80);
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      final name = picked.name.toLowerCase();
      final ext = name.endsWith('.png') ? 'png' : name.endsWith('.webp') ? 'webp' : 'jpeg';
      setState(() => _newPhotos.add(_NewPhoto(bytes, 'data:image/$ext;base64,${base64Encode(bytes)}')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  void _photoSourceSheet() {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: PurchasesLang.direction,
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.photo_camera_outlined),
                title: Text(tr('camera')),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _pickPhoto(ImageSource.camera);
                },
              ),
              ListTile(
                leading: const Icon(Icons.photo_library_outlined),
                title: Text(tr('gallery')),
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

  String _iso(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  double? _parseNum(String s) {
    final latin = s.trim().replaceAllMapped(RegExp('[٠-٩]'), (m) => '${m[0]!.codeUnitAt(0) - 0x0660}').replaceAll(',', '.').replaceAll('٫', '.');
    return double.tryParse(latin);
  }

  bool get _needsSupplier => !_isEdit && _status != 'requested';

  bool get _valid {
    if (_title.text.trim().isEmpty || _desc.text.trim().isEmpty) return false;
    if (_photoCount < 1) return false;
    final q = _parseNum(_qty.text);
    if (q == null || q <= 0) return false;
    if (_needsSupplier && (_newSupplier ? _supplierName.text.trim().isEmpty : _supplierId == null)) return false;
    if (_kind == null) return false;
    if (_kind == 'machine_part' && _equipment.text.trim().isEmpty) return false;
    return true;
  }

  Future<void> _submit() async {
    if (!_valid || _saving) return;
    setState(() => _saving = true);
    final body = <String, dynamic>{
      'title': _title.text.trim(),
      'description': _desc.text.trim(),
      'quantity': _parseNum(_qty.text),
      'unit': _unit.text.trim(),
      'priority': _priority,
      'work_order_id': _workOrderId,
      'inventory_item_id': _inventoryItemId,
      if ((_meta?.assignees.isNotEmpty ?? false) && !_meta!.ownOnly) 'assigned_to_user': _assignee,
      'equipment_name': _equipment.text.trim(),
      'item_kind': _kind,
      if (_kind == 'machine_part') 'equipment_id': _machineId,
      'needed_by': _neededBy == null ? null : _iso(_neededBy!),
      'cost': _cost.text.trim().isEmpty ? null : _parseNum(_cost.text),
    };
    try {
      if (_isEdit) {
        if (_status != 'requested') {
          body['po_number'] = _po.text.trim();
          body['expected_arrival'] = _expected == null ? null : _iso(_expected!);
          if (_supplierId != null) body['supplier_id'] = _supplierId;
        }
        if (_newPhotos.isNotEmpty) body['photos_add'] = _newPhotos.map((p) => p.dataUrl).toList();
        if (_removedPhotos.isNotEmpty) body['photos_remove'] = _removedPhotos;
        await _service.update(widget.existing!.id, body);
      } else {
        // الطلب الجديد يبدأ دائمًا في «مشتريات مطلوبة» (طلب خالد 2026-12-16).
        body['status'] = 'requested';
        body['photos'] = _newPhotos.map((p) => p.dataUrl).toList();
        if (_status != 'requested') {
          if (_newSupplier) {
            body['supplier_name'] = _supplierName.text.trim();
          } else {
            body['supplier_id'] = _supplierId;
          }
          body['po_number'] = _po.text.trim();
          if (_expected != null) body['expected_arrival'] = _iso(_expected!);
        }
        await _service.create(body);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_isEdit ? tr('saved') : tr('created_ok'))));
      Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      setState(() => _saving = false);
    }
  }

  InputDecoration _dec(String label, {bool optional = false}) => InputDecoration(
        labelText: optional ? '$label (${tr('optional')})' : label,
        border: const OutlineInputBorder(),
        filled: true,
        fillColor: AppColors.surface,
      );

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: PurchasesLang.code,
      builder: (context, _, __) => Directionality(textDirection: PurchasesLang.direction, child: _scaffold(context)),
    );
  }

  Widget _scaffold(BuildContext context) {
    final meta = _meta;
    return Scaffold(
      appBar: AppBar(
        title: Text(_isEdit ? tr('edit_purchase') : tr('new_purchase'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
        actions: [
          TextButton.icon(onPressed: PurchasesLang.toggle, icon: const Icon(Icons.translate, size: 18), label: Text(tr('language'))),
        ],
      ),
      body: meta == null
          ? Center(child: _loadError != null ? Text(_loadError!, style: const TextStyle(color: AppColors.textMuted)) : const CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              children: [
                _sectionTitle(tr('photos')),
                _photosRow(),
                const SizedBox(height: 18),
                TextField(controller: _title, onChanged: (_) => setState(() {}), decoration: _dec(tr('part_name'))),
                const SizedBox(height: 12),
                TextField(
                  controller: _desc,
                  onChanged: (_) => setState(() {}),
                  maxLines: 4,
                  decoration: _dec(tr('description')).copyWith(hintText: tr('description_hint')),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _qty,
                        onChanged: (_) => setState(() {}),
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: _dec(tr('quantity')),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(child: TextField(controller: _unit, decoration: _dec(tr('unit')))),
                  ],
                ),
                const SizedBox(height: 16),
                _sectionTitle(tr('priority')),
                SegmentedButton<String>(
                  segments: [
                    ButtonSegment(value: 'normal', label: Text(tr('normal'))),
                    ButtonSegment(value: 'urgent', label: Text(tr('urgent')), icon: const Icon(Icons.priority_high, size: 16)),
                  ],
                  selected: {_priority},
                  onSelectionChanged: (s) => setState(() => _priority = s.first),
                ),
                if (_isEdit && _status != 'requested') ...[
                  const SizedBox(height: 12),
                  _supplierFields(meta),
                ],
                const SizedBox(height: 16),
                if (meta.assignees.isNotEmpty && !meta.ownOnly) ...[
                  _assigneeField(meta),
                  const SizedBox(height: 16),
                ],
                DropdownButtonFormField<String?>(
                  value: _workOrders(meta).any((w) => w.id == _workOrderId) ? _workOrderId : null,
                  isExpanded: true,
                  itemHeight: null,
                  decoration: _dec(tr('work_order'), optional: true),
                  // المختار بسطر واحد داخل الخانة، وتفاصيله كاملة في البطاقة تحتها.
                  selectedItemBuilder: (_) => [
                    Text(tr('none')),
                    for (final w in _workOrders(meta)) Text('#${pNum(w.id)} — ${w.summary}', maxLines: 1, overflow: TextOverflow.ellipsis),
                  ],
                  items: [
                    DropdownMenuItem<String?>(value: null, child: Text(tr('none'))),
                    for (final w in _workOrders(meta)) DropdownMenuItem<String?>(value: w.id, child: _workOrderTile(w)),
                  ],
                  onChanged: (v) => setState(() {
                    _workOrderId = v;
                    if (v != null && _equipment.text.trim().isEmpty) {
                      _equipment.text = meta.workOrderEquipment[v] ?? '';
                      _matchMachine(meta);
                    }
                  }),
                ),
                for (final w in _workOrders(meta).where((w) => w.id == _workOrderId)) _workOrderDetails(w),
                const SizedBox(height: 16),
                _kindFields(meta),
                const SizedBox(height: 12),
                DropdownButtonFormField<String?>(
                  value: meta.inventoryItems.any((i) => i.id == _inventoryItemId) ? _inventoryItemId : null,
                  isExpanded: true,
                  decoration: _dec(tr('inventory_item'), optional: true),
                  items: [
                    DropdownMenuItem<String?>(value: null, child: Text(tr('none'))),
                    for (final i in meta.inventoryItems) DropdownMenuItem<String?>(value: i.id, child: Text(i.label, overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: (v) => setState(() => _inventoryItemId = v),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _cost,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: _dec(tr('cost'), optional: true),
                ),
                const SizedBox(height: 12),
                _dateButton(tr('needed_by'), _neededBy, (d) => setState(() => _neededBy = d)),
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: _valid && !_saving ? _submit : null,
                  style: FilledButton.styleFrom(backgroundColor: _accent, padding: const EdgeInsets.symmetric(vertical: 14)),
                  child: _saving
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : Text(_isEdit ? tr('save') : tr('send'), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                ),
                if (_photoCount < 1)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(tr('photo_required'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                  ),
              ],
            ),
    );
  }

  /// أوامر العمل المفتوحة، ومعها أمر العمل المرتبط بالطلب أصلًا لو أُنجز بعد الربط.
  List<PurchaseWorkOrder> _workOrders(PurchasesMeta meta) {
    final e = widget.existing;
    final linked = e?.workOrderId;
    if (linked == null || meta.workOrders.any((w) => w.id == linked)) return meta.workOrders;
    return [
      PurchaseWorkOrder(id: linked, description: e!.workOrderDescription ?? '', equipment: e.workOrderEquipment),
      ...meta.workOrders,
    ];
  }

  String _workOrderSub(PurchaseWorkOrder w) => [
        '#${pNum(w.id)}',
        if (w.equipment != null) w.equipment!,
        if (w.createdAt != null) pDate(w.createdAt!),
      ].join(' • ');

  Widget _workOrderTile(PurchaseWorkOrder w) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(w.summary, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
            const SizedBox(height: 2),
            Text(_workOrderSub(w), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
          ],
        ),
      );

  Widget _workOrderDetails(PurchaseWorkOrder w) => Container(
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(10), border: Border.all(color: AppColors.border)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(_workOrderSub(w), style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
            if (w.description.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(w.description, style: const TextStyle(fontSize: 13.5)),
            ],
          ],
        ),
      );

  /// «المكلّف بالشراء»: مهند أو أحمد السراجي (القائمة من السيرفر)، أو بدون.
  Widget _assigneeField(PurchasesMeta meta) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sectionTitle('${tr('assignee')} (${tr('optional')})'),
          SegmentedButton<String>(
            showSelectedIcon: false,
            style: SegmentedButton.styleFrom(
              minimumSize: const Size(0, 50),
              padding: const EdgeInsets.symmetric(horizontal: 6),
              textStyle: const TextStyle(fontSize: 13),
            ),
            segments: [
              ButtonSegment(value: '', label: Text(tr('none'))),
              for (final a in meta.assignees) ButtonSegment(value: a.id, label: Text(a.label, textAlign: TextAlign.center)),
            ],
            selected: {meta.assignees.any((a) => a.id == _assignee) ? _assignee! : ''},
            onSelectionChanged: (s) => setState(() => _assignee = s.first.isEmpty ? null : s.first),
          ),
          if (_assignee == null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(tr('assignee_none_hint'), style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
            ),
        ],
      );

  /// يربط النص المكتوب بمكينة من القائمة لو تطابق الاسم (بلا فرق مسافات أو حروف كبيرة).
  void _matchMachine(PurchasesMeta meta) {
    String norm(String v) => v.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
    final t = norm(_equipment.text);
    _machineId = null;
    for (final m in meta.machines) {
      if (norm(m.label) == t) {
        _machineId = m.id;
        break;
      }
    }
  }

  /// «نوع الطلب» إلزامي: عدة استهلاكية (المعدة اختيارية كما كانت) أو قطعة لمكينة
  /// (اسم المكينة إلزامي، من القائمة أو جديد يُضاف لقائمة المكائن).
  Widget _kindFields(PurchasesMeta meta) {
    final isPart = _kind == 'machine_part';
    final newMachine = isPart && _machineId == null && _equipment.text.trim().isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionTitle(tr('item_kind')),
        SegmentedButton<String>(
          emptySelectionAllowed: true,
          segments: [
            ButtonSegment(value: 'consumable', label: Text(tr('kind_consumable')), icon: const Icon(Icons.handyman_outlined, size: 16)),
            ButtonSegment(value: 'machine_part', label: Text(tr('kind_machine_part')), icon: const Icon(Icons.precision_manufacturing_outlined, size: 16)),
          ],
          selected: _kind == null ? <String>{} : {_kind!},
          onSelectionChanged: (s) => setState(() {
            if (s.isEmpty) return; // لا يُلغى الاختيار بعد اختياره
            _kind = s.first;
            if (_kind == 'machine_part') _matchMachine(meta);
          }),
        ),
        if (_kind == null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(tr('kind_required'), style: const TextStyle(fontSize: 12, color: Color(0xFFC62828))),
          ),
        const SizedBox(height: 12),
        if (isPart)
          RawAutocomplete<PurchaseOption>(
            textEditingController: _equipment,
            focusNode: _machineFocus,
            displayStringForOption: (o) => o.label,
            optionsBuilder: (v) {
              final q = v.text.trim().toLowerCase();
              final all = meta.machines;
              final hits = q.isEmpty ? all : all.where((m) => m.label.toLowerCase().contains(q));
              return hits.take(30);
            },
            onSelected: (o) => setState(() => _machineId = o.id),
            fieldViewBuilder: (context, controller, focus, onSubmit) => TextField(
              controller: controller,
              focusNode: focus,
              onChanged: (_) => setState(() => _matchMachine(meta)),
              decoration: _dec(tr('machine')).copyWith(
                hintText: tr('machine_hint'),
                helperText: newMachine ? tr('machine_new') : null,
                suffixIcon: const Icon(Icons.arrow_drop_down),
              ),
            ),
            optionsViewBuilder: (context, onSelected, options) => Align(
              alignment: AlignmentDirectional.topStart,
              child: Material(
                elevation: 4,
                borderRadius: BorderRadius.circular(10),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 260, maxWidth: 520),
                  child: ListView(
                    padding: EdgeInsets.zero,
                    shrinkWrap: true,
                    children: [
                      for (final o in options)
                        ListTile(
                          dense: true,
                          leading: const Icon(Icons.precision_manufacturing_outlined, size: 18),
                          title: Text(o.label),
                          onTap: () => onSelected(o),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          )
        else
          TextField(controller: _equipment, onChanged: (_) => setState(() {}), decoration: _dec(tr('equipment'), optional: true)),
      ],
    );
  }

  Widget _sectionTitle(String t) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(t, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: AppColors.textSecondary)),
      );

  Widget _supplierFields(PurchasesMeta meta) {
    final useNew = _newSupplier || meta.suppliers.isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!useNew)
          DropdownButtonFormField<String>(
            value: meta.suppliers.any((s) => s.id == _supplierId) ? _supplierId : null,
            isExpanded: true,
            decoration: _dec(tr('supplier')),
            items: [for (final s in meta.suppliers) DropdownMenuItem(value: s.id, child: Text(s.label, overflow: TextOverflow.ellipsis))],
            onChanged: (v) => setState(() => _supplierId = v),
          )
        else if (!_isEdit)
          TextField(controller: _supplierName, onChanged: (_) => setState(() {}), decoration: _dec(tr('supplier_name'))),
        if (!_isEdit && meta.suppliers.isNotEmpty)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: () => setState(() => _newSupplier = !_newSupplier),
              icon: Icon(_newSupplier ? Icons.list : Icons.add, size: 18),
              label: Text(_newSupplier ? tr('supplier') : tr('new_supplier')),
            ),
          ),
        const SizedBox(height: 12),
        TextField(controller: _po, decoration: _dec(tr('po_number'), optional: true)),
        const SizedBox(height: 12),
        _dateButton(tr('expected_arrival'), _expected, (d) => setState(() => _expected = d)),
      ],
    );
  }

  Widget _dateButton(String label, DateTime? value, ValueChanged<DateTime?> onPick) {
    return OutlinedButton.icon(
      style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14), alignment: AlignmentDirectional.centerStart),
      icon: const Icon(Icons.event_outlined, size: 18),
      label: Row(
        children: [
          Expanded(child: Text(value == null ? '$label (${tr('optional')})' : '$label: ${pDate(value)}')),
          if (value != null) InkWell(onTap: () => onPick(null), child: const Icon(Icons.close, size: 16)),
        ],
      ),
      onPressed: () async {
        final now = DateTime.now();
        final d = await showDatePicker(
          context: context,
          initialDate: value ?? now,
          firstDate: now.subtract(const Duration(days: 365)),
          lastDate: now.add(const Duration(days: 365 * 2)),
        );
        if (d != null) onPick(d);
      },
    );
  }

  Widget _photosRow() {
    final tiles = <Widget>[];
    for (final path in _keptPhotos) {
      final url = path.startsWith('http') ? path : PurchaseRequest.fromApi({'id': 0, 'photos': [path]}).photoUrls.first;
      tiles.add(_photoTile(Image.network(url, fit: BoxFit.cover), () {
        setState(() {
          _keptPhotos.remove(path);
          _removedPhotos.add(path);
        });
      }));
    }
    for (final p in _newPhotos) {
      tiles.add(_photoTile(Image.memory(p.bytes, fit: BoxFit.cover), () => setState(() => _newPhotos.remove(p))));
    }
    if (_photoCount < 3) {
      tiles.add(InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: _photoSourceSheet,
        child: Container(
          width: 88,
          height: 88,
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: _photoCount == 0 ? _accent : AppColors.border, width: _photoCount == 0 ? 1.5 : 1),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.add_a_photo_outlined, color: _accent),
              const SizedBox(height: 4),
              Text(tr('add_photo'), style: const TextStyle(fontSize: 11, color: AppColors.textSecondary)),
            ],
          ),
        ),
      ));
    }
    return Wrap(spacing: 10, runSpacing: 10, children: tiles);
  }

  Widget _photoTile(Widget image, VoidCallback onRemove) {
    return Stack(
      children: [
        ClipRRect(borderRadius: BorderRadius.circular(12), child: SizedBox(width: 88, height: 88, child: image)),
        PositionedDirectional(
          top: 4,
          end: 4,
          child: InkWell(
            onTap: onRemove,
            child: Container(
              decoration: BoxDecoration(color: Colors.black.withOpacity(0.55), shape: BoxShape.circle),
              padding: const EdgeInsets.all(3),
              child: const Icon(Icons.close, size: 14, color: Colors.white),
            ),
          ),
        ),
      ],
    );
  }
}
