import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../services/api_client.dart';
import '../../theme/app_theme.dart';
import 'purchase_invoices_service.dart';
import 'purchases_board.dart' show kPurchasesColor, statusColor;
import 'purchases_strings.dart';

const int _kMaxInvoiceBytes = 8 * 1024 * 1024;

/// يختار ملف الفاتورة (PDF أو صورة) ويعيده data URL كما يتوقع السيرفر. null = أُلغي.
Future<String?> pickInvoiceFile(BuildContext context) async {
  final source = await showModalBottomSheet<String>(
    context: context,
    builder: (ctx) => Directionality(
      textDirection: PurchasesLang.direction,
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text(tr('attach_invoice'), style: const TextStyle(fontWeight: FontWeight.bold))),
            ListTile(leading: const Icon(Icons.picture_as_pdf_outlined), title: Text(tr('invoice_pdf')), onTap: () => Navigator.of(ctx).pop('pdf')),
            ListTile(leading: const Icon(Icons.photo_camera_outlined), title: Text(tr('invoice_photo_camera')), onTap: () => Navigator.of(ctx).pop('camera')),
            ListTile(leading: const Icon(Icons.photo_library_outlined), title: Text(tr('invoice_photo_gallery')), onTap: () => Navigator.of(ctx).pop('gallery')),
          ],
        ),
      ),
    ),
  );
  if (source == null) return null;
  Uint8List? bytes;
  String mime = 'application/pdf';
  if (source == 'pdf') {
    // file_picker 13: pickFile يرجع ملفًا واحدًا (أو null عند الإلغاء) وتُقرأ بياناته بـ readAsBytes.
    final f = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: const ['pdf', 'jpg', 'jpeg', 'png', 'webp']);
    if (f == null) return null;
    bytes = await f.readAsBytes();
    final ext = (f.extension ?? '').toLowerCase();
    mime = ext == 'pdf' ? 'application/pdf' : ext == 'png' ? 'image/png' : ext == 'webp' ? 'image/webp' : 'image/jpeg';
  } else {
    // دقة أعلى من صور الطلبات: الأرقام الصغيرة في الفاتورة يجب أن تبقى مقروءة.
    final picked = await ImagePicker().pickImage(
      source: source == 'camera' ? ImageSource.camera : ImageSource.gallery,
      maxWidth: 2400,
      imageQuality: 85,
    );
    if (picked == null) return null;
    bytes = await picked.readAsBytes();
    final name = picked.name.toLowerCase();
    mime = name.endsWith('.png') ? 'image/png' : name.endsWith('.webp') ? 'image/webp' : 'image/jpeg';
  }
  if (bytes == null || bytes.isEmpty) return null;
  if (bytes.length > _kMaxInvoiceBytes) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('file_too_big'))));
    return null;
  }
  return 'data:$mime;base64,${base64Encode(bytes)}';
}

/// يرفع فاتورة لطلب [requestId] ثم يفتح شاشة مراجعتها. يرجع true لو تغيّر شيء.
Future<bool> uploadInvoiceFor(BuildContext context, String requestId) async {
  final file = await pickInvoiceFile(context);
  if (file == null || !context.mounted) return false;
  final messenger = ScaffoldMessenger.of(context);
  messenger.showSnackBar(SnackBar(content: Text(tr('uploading')), duration: const Duration(seconds: 20)));
  try {
    final detail = await PurchaseInvoicesService.instance.upload(fileDataUrl: file, requestIds: [requestId]);
    messenger.hideCurrentSnackBar();
    if (!context.mounted) return true;
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => InvoiceReviewScreen(id: detail.invoice.id)));
    return true;
  } on ApiException catch (e) {
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(content: Text(e.message)));
    return false;
  }
}

Future<void> openInvoiceFile(InvoiceHeader inv) async {
  await launchUrl(Uri.parse(inv.fileLink()), mode: LaunchMode.externalApplication);
}

String invoiceStatusLabel(String status) {
  switch (status) {
    case 'approved':
      return tr('invoice_approved');
    case 'analyzing':
      return tr('invoice_analyzing');
    default:
      return tr('invoice_review');
  }
}

Color invoiceStatusColor(String status) {
  switch (status) {
    case 'approved':
      return AppColors.successText;
    case 'analyzing':
      return const Color(0xFF1D5FA8);
    default:
      return const Color(0xFFB45309);
  }
}

/// قسم «الفواتير» في تفاصيل الطلب (يظهر لقسم المشتريات والإدارة فقط).
class PurchaseInvoicesSection extends StatefulWidget {
  final String requestId;
  final String requestStatus;
  final VoidCallback? onChanged;
  const PurchaseInvoicesSection({super.key, required this.requestId, required this.requestStatus, this.onChanged});

  @override
  State<PurchaseInvoicesSection> createState() => _PurchaseInvoicesSectionState();
}

class _PurchaseInvoicesSectionState extends State<PurchaseInvoicesSection> {
  List<InvoiceHeader>? _list;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final list = await PurchaseInvoicesService.instance.listForRequest(widget.requestId);
      if (mounted) setState(() { _list = list; _error = null; });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  Future<void> _open(InvoiceHeader inv) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => InvoiceReviewScreen(id: inv.id)));
    await _load();
    widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final canUpload = widget.requestStatus != 'requested';
    final list = _list;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(tr('invoices'), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold))),
            if (canUpload)
              TextButton.icon(
                onPressed: () async {
                  if (await uploadInvoiceFor(context, widget.requestId)) {
                    await _load();
                    widget.onChanged?.call();
                  }
                },
                icon: const Icon(Icons.receipt_long_outlined, size: 18),
                label: Text(tr('attach_invoice')),
                style: TextButton.styleFrom(foregroundColor: kPurchasesColor),
              ),
          ],
        ),
        if (_error != null)
          Text(_error!, style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted))
        else if (list == null)
          const Padding(padding: EdgeInsets.all(8), child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))))
        else if (list.isEmpty)
          Text(tr('no_invoices'), style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted))
        else
          for (final inv in list)
            Card(
              margin: const EdgeInsets.only(bottom: 8),
              elevation: 0,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: const BorderSide(color: AppColors.border)),
              child: ListTile(
                onTap: () => _open(inv),
                leading: Icon(inv.isPdf ? Icons.picture_as_pdf_outlined : Icons.image_outlined, color: kPurchasesColor),
                title: Text(
                  '${tr('invoice')} ${inv.invoiceNumber ?? '#${pNum(inv.id)}'}${inv.supplierName != null ? ' — ${inv.supplierName}' : ''}',
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  [
                    invoiceStatusLabel(inv.status),
                    if (inv.total != null) pMoney(inv.total!),
                    if (inv.requestIds.length > 1) '${pNum(inv.requestIds.length)} ${PurchasesLang.isEn ? 'requests' : 'طلبات'}',
                  ].join(' · '),
                  style: TextStyle(fontSize: 12, color: invoiceStatusColor(inv.status)),
                ),
                trailing: const Icon(Icons.chevron_left),
              ),
            ),
      ],
    );
  }
}

/// شاشة مراجعة الفاتورة واعتمادها: رأس الفاتورة، الطلبات المغطاة، البنود (قابلة للتعديل)،
/// التنبيهات، ثم «اعتماد». بعد الاعتماد تصبح للعرض فقط.
class InvoiceReviewScreen extends StatefulWidget {
  final String id;
  const InvoiceReviewScreen({super.key, required this.id});

  @override
  State<InvoiceReviewScreen> createState() => _InvoiceReviewScreenState();
}

class _InvoiceReviewScreenState extends State<InvoiceReviewScreen> {
  final _service = PurchaseInvoicesService.instance;
  InvoiceDetail? _d;
  String? _error;
  bool _busy = false;
  bool _dirty = false;
  Timer? _poll;

  // حقول الرأس
  String? _supplierId;
  final _supplierName = TextEditingController();
  final _number = TextEditingController();
  final _date = TextEditingController();
  final _subtotal = TextEditingController();
  final _tax = TextEditingController();
  final _total = TextEditingController();
  final _reason = TextEditingController();
  final _notes = TextEditingController();
  List<String> _requestIds = [];
  List<InvoiceLine> _lines = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _poll?.cancel();
    for (final c in [_supplierName, _number, _date, _subtotal, _tax, _total, _reason, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  String _numText(double? v) => v == null ? '' : (v == v.roundToDouble() ? v.toInt().toString() : v.toString());
  double? _parse(String s) {
    final t = s.trim().replaceAll(',', '.');
    // أرقام هندية → لاتينية
    const east = '٠١٢٣٤٥٦٧٨٩';
    final buf = StringBuffer();
    for (final ch in t.split('')) {
      final i = east.indexOf(ch);
      buf.write(i >= 0 ? '$i' : ch == '٫' ? '.' : ch);
    }
    return t.isEmpty ? null : double.tryParse(buf.toString());
  }

  void _apply(InvoiceDetail d) {
    final inv = d.invoice;
    _d = d;
    _supplierId = inv.supplierId;
    _supplierName.text = inv.supplierId == null ? (inv.supplierNameRaw ?? '') : '';
    _number.text = inv.invoiceNumber ?? '';
    _date.text = inv.invoiceDate == null ? '' : inv.invoiceDate!.toIso8601String().substring(0, 10);
    _subtotal.text = _numText(inv.subtotal);
    _tax.text = _numText(inv.tax);
    _total.text = _numText(inv.total);
    _reason.text = inv.totalMismatchReason ?? '';
    _notes.text = inv.notes ?? '';
    _requestIds = d.requests.map((r) => r.id).toList();
    _lines = d.lines;
    _dirty = false;
    _poll?.cancel();
    if (inv.isAnalyzing) {
      // نسأل كل ٤ ثوانٍ حتى تنتهي القراءة.
      _poll = Timer(const Duration(seconds: 4), _load);
    }
  }

  Future<void> _load() async {
    try {
      final d = await _service.fetch(widget.id);
      if (!mounted) return;
      if (_dirty && !d.invoice.isAnalyzing && _d?.invoice.isAnalyzing != true) return; // لا نمسح تعديلات المستخدم
      setState(() { _apply(d); _error = null; });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  void _say(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Map<String, dynamic> _body() => {
        if (_supplierId != null) 'supplier_id': int.tryParse(_supplierId!),
        if (_supplierId == null) 'supplier_name': _supplierName.text.trim(),
        'invoice_number': _number.text.trim(),
        'invoice_date': _date.text.trim(),
        'subtotal': _parse(_subtotal.text),
        'tax': _parse(_tax.text),
        'total': _parse(_total.text),
        'total_mismatch_reason': _reason.text.trim(),
        'notes': _notes.text.trim(),
        'request_ids': _requestIds.map(int.parse).toList(),
        'lines': _lines.map((l) => l.toApi()).toList(),
      };

  Future<bool> _save({bool quiet = false}) async {
    setState(() => _busy = true);
    try {
      final d = await _service.save(widget.id, _body());
      if (!mounted) return true;
      setState(() => _apply(d));
      if (!quiet) _say(tr('saved'));
      return true;
    } on ApiException catch (e) {
      _say(e.message);
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirm(String text) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: PurchasesLang.direction,
        child: AlertDialog(
          content: Text(text),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(tr('cancel'))),
            TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(tr('confirm'))),
          ],
        ),
      ),
    );
    return ok == true;
  }

  Future<void> _approve() async {
    if (!await _confirm(tr('approve_confirm'))) return;
    if (_dirty && !await _save(quiet: true)) return;
    setState(() => _busy = true);
    try {
      final d = await _service.approve(widget.id);
      if (!mounted) return;
      setState(() => _apply(d));
      final s = d.summary ?? const {};
      int n(String k) => (s[k] is List) ? (s[k] as List).length : 0;
      _say('${tr('approved_ok')}: ${tr('approved_summary').replaceAll('{s}', pNum(n('supplied'))).replaceAll('{c}', pNum(n('createdItems'))).replaceAll('{l}', pNum(n('linked'))).replaceAll('{f}', pNum(n('costFilled')))}');
    } on ApiException catch (e) {
      _say(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reanalyze() async {
    if (!await _confirm(tr('reanalyze_confirm'))) return;
    setState(() => _busy = true);
    try {
      final d = await _service.reanalyze(widget.id);
      if (mounted) setState(() => _apply(d));
    } on ApiException catch (e) {
      _say(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    if (!await _confirm(tr('delete_invoice_confirm'))) return;
    try {
      await _service.remove(widget.id);
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      _say(e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: PurchasesLang.code,
      builder: (context, _, __) => Directionality(textDirection: PurchasesLang.direction, child: _scaffold()),
    );
  }

  Widget _scaffold() {
    final d = _d;
    final editable = d != null && d.invoice.status == 'review';
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('invoice_review_title'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
        actions: [
          IconButton(onPressed: PurchasesLang.toggle, tooltip: tr('language'), icon: const Icon(Icons.translate)),
          if (d != null) IconButton(onPressed: () => openInvoiceFile(d.invoice), tooltip: tr('open_file'), icon: const Icon(Icons.open_in_new)),
          if (editable) IconButton(onPressed: _busy ? null : _delete, tooltip: tr('delete'), icon: const Icon(Icons.delete_outline)),
        ],
      ),
      bottomNavigationBar: editable
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _busy || !_dirty ? null : () => _save(),
                        child: Text(_dirty ? '${tr('save')} •' : tr('save')),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: FilledButton.icon(
                        onPressed: _busy ? null : _approve,
                        style: FilledButton.styleFrom(backgroundColor: AppColors.successText),
                        icon: const Icon(Icons.verified_outlined, size: 18),
                        label: Text(tr('approve')),
                      ),
                    ),
                  ],
                ),
              ),
            )
          : null,
      body: d == null
          ? Center(child: _error != null ? Text(_error!, style: const TextStyle(color: AppColors.textMuted)) : const CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                _statusBanner(d),
                const SizedBox(height: 12),
                _headerCard(d, editable),
                const SizedBox(height: 14),
                _requestsCard(d, editable),
                const SizedBox(height: 14),
                if (d.warnings.isNotEmpty && !_dirty) ...[_warnings(d), const SizedBox(height: 14)],
                Row(
                  children: [
                    Expanded(child: Text('${tr('lines')} (${pNum(_lines.length)})', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold))),
                    if (editable)
                      TextButton.icon(
                        onPressed: () => setState(() {
                          _lines.add(InvoiceLine(description: '', quantity: 1, requestId: _requestIds.length == 1 ? _requestIds.first : null));
                          _dirty = true;
                        }),
                        icon: const Icon(Icons.add, size: 18),
                        label: Text(tr('add_line')),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                for (var i = 0; i < _lines.length; i++) _lineCard(d, i, editable),
                if (editable) ...[
                  const SizedBox(height: 8),
                  TextField(
                    controller: _reason,
                    onChanged: (_) => _dirty = true,
                    decoration: InputDecoration(labelText: tr('mismatch_reason'), helperText: tr('mismatch_reason_hint'), helperMaxLines: 2),
                  ),
                  const SizedBox(height: 8),
                  TextField(controller: _notes, onChanged: (_) => _dirty = true, decoration: InputDecoration(labelText: tr('notes')), maxLines: 2),
                ],
              ],
            ),
    );
  }

  Widget _statusBanner(InvoiceDetail d) {
    final inv = d.invoice;
    String text;
    IconData icon;
    Color color = invoiceStatusColor(inv.status);
    if (inv.isAnalyzing) {
      text = tr('analyzing_wait');
      icon = Icons.auto_awesome;
    } else if (inv.isApproved) {
      text = '${tr('invoice_approved')}${inv.approvedBy != null ? ' — ${inv.approvedBy}' : ''}';
      icon = Icons.verified_outlined;
    } else if (inv.aiError != null) {
      text = inv.aiError!;
      icon = Icons.error_outline;
      color = const Color(0xFFC62828);
    } else if (inv.aiUsed) {
      text = tr('ai_read_done');
      icon = Icons.auto_awesome;
    } else {
      text = d.ai ? tr('invoice_review') : tr('ai_off');
      icon = Icons.edit_note;
    }
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: color.withOpacity(0.08), borderRadius: BorderRadius.circular(12), border: Border.all(color: color.withOpacity(0.35))),
      child: Row(
        children: [
          if (inv.isAnalyzing)
            const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
          else
            Icon(icon, color: color, size: 20),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: TextStyle(fontSize: 13, color: color, fontWeight: FontWeight.w600))),
          if (inv.status == 'review' && d.ai)
            TextButton(onPressed: _busy ? null : _reanalyze, child: Text(tr('reanalyze'))),
        ],
      ),
    );
  }

  Widget _box(List<Widget> children) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.border)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      );

  Widget _field(TextEditingController c, String label, {bool number = false, bool enabled = true, String? hint}) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TextField(
          controller: c,
          enabled: enabled,
          keyboardType: number ? const TextInputType.numberWithOptions(decimal: true) : null,
          onChanged: (_) => setState(() => _dirty = true),
          decoration: InputDecoration(labelText: label, hintText: hint, isDense: true),
        ),
      );

  Widget _headerCard(InvoiceDetail d, bool editable) {
    final inv = d.invoice;
    return _box([
      DropdownButtonFormField<String?>(
        value: d.suppliers.any((s) => s.$1 == _supplierId) ? _supplierId : null,
        isExpanded: true,
        decoration: InputDecoration(labelText: tr('supplier'), isDense: true),
        items: [
          DropdownMenuItem<String?>(value: null, child: Text(tr('new_supplier'))),
          for (final s in d.suppliers) DropdownMenuItem<String?>(value: s.$1, child: Text(s.$2, overflow: TextOverflow.ellipsis)),
        ],
        onChanged: editable ? (v) => setState(() { _supplierId = v; _dirty = true; }) : null,
      ),
      const SizedBox(height: 8),
      if (_supplierId == null) _field(_supplierName, tr('supplier_name'), enabled: editable),
      Row(children: [
        Expanded(child: _field(_number, tr('invoice_number'), enabled: editable)),
        const SizedBox(width: 10),
        Expanded(child: _field(_date, tr('invoice_date'), enabled: editable, hint: 'YYYY-MM-DD')),
      ]),
      Row(children: [
        Expanded(child: _field(_subtotal, tr('subtotal'), number: true, enabled: editable)),
        const SizedBox(width: 8),
        Expanded(child: _field(_tax, tr('tax'), number: true, enabled: editable)),
        const SizedBox(width: 8),
        Expanded(child: _field(_total, tr('total'), number: true, enabled: editable)),
      ]),
      if (inv.aiNotes != null) Text(inv.aiNotes!, style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
      Text(
        [
          if (inv.uploadedBy != null) '${tr('uploaded_by')}: ${inv.uploadedBy}',
          if (inv.approvedBy != null) '${tr('approved_by')}: ${inv.approvedBy}',
        ].join(' · '),
        style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted),
      ),
    ]);
  }

  Widget _requestsCard(InvoiceDetail d, bool editable) {
    final all = {for (final r in [...d.requests, ...d.candidates]) r.id: r};
    final linked = _requestIds.map((id) => all[id]).whereType<InvoiceRequestRef>().toList();
    return _box([
      Text(tr('invoice_requests'), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold)),
      const SizedBox(height: 6),
      for (final r in linked)
        Row(
          children: [
            Icon(Icons.circle, size: 9, color: statusColor(r.status)),
            const SizedBox(width: 8),
            Expanded(child: Text('#${pNum(r.id)} ${r.title} — ${pQty(r.quantity)} ${r.unit}', style: const TextStyle(fontSize: 13))),
            if (editable && _requestIds.length > 1)
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.close, size: 16),
                onPressed: () => setState(() {
                  _requestIds.remove(r.id);
                  for (final l in _lines) {
                    if (l.requestId == r.id) l.requestId = null;
                  }
                  _dirty = true;
                }),
              ),
          ],
        ),
      if (editable && d.candidates.isNotEmpty)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            onPressed: () => _pickOtherRequests(d),
            icon: const Icon(Icons.playlist_add, size: 18),
            label: Text(tr('invoice_other_requests')),
          ),
        ),
    ]);
  }

  Future<void> _pickOtherRequests(InvoiceDetail d) async {
    final chosen = Set<String>.from(_requestIds);
    final result = await showModalBottomSheet<Set<String>>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Directionality(
        textDirection: PurchasesLang.direction,
        child: StatefulBuilder(
          builder: (ctx, setSheet) => SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.75),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    title: Text(tr('invoice_other_requests'), style: const TextStyle(fontWeight: FontWeight.bold)),
                    subtitle: Text(tr('invoice_other_hint')),
                  ),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final r in d.candidates)
                          CheckboxListTile(
                            value: chosen.contains(r.id),
                            onChanged: (v) => setSheet(() => v == true ? chosen.add(r.id) : chosen.remove(r.id)),
                            title: Text('#${pNum(r.id)} ${r.title}', style: const TextStyle(fontSize: 13.5)),
                            subtitle: Text(
                              [statusLabel(r.status), if (r.supplierName != null) r.supplierName!, if (r.sameSupplier) tr('same_supplier')].join(' · '),
                              style: TextStyle(fontSize: 12, color: r.sameSupplier ? kPurchasesColor : AppColors.textMuted),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: FilledButton(onPressed: () => Navigator.of(ctx).pop(chosen), child: Text(tr('confirm'))),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (result == null) return;
    setState(() {
      _requestIds = [..._requestIds.where(result.contains), ...result.where((id) => !_requestIds.contains(id))];
      _dirty = true;
    });
    // نحفظ فورًا ليعيد السيرفر البنود المقترحة والتنبيهات للطلبات الجديدة.
    await _save(quiet: true);
  }

  Widget _warnings(InvoiceDetail d) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: const Color(0xFFFFF7E6), borderRadius: BorderRadius.circular(12), border: Border.all(color: const Color(0xFFF0C36D))),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('warnings'), style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF8A5A00))),
            const SizedBox(height: 4),
            for (final w in d.warnings)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text('• ${w.message}', style: const TextStyle(fontSize: 12.5, color: Color(0xFF6B4600))),
              ),
          ],
        ),
      );

  String? _matchLabel(String? source) {
    switch (source) {
      case 'part_no':
        return tr('match_part_no');
      case 'alias':
        return tr('match_alias');
      case 'request':
        return tr('match_request');
      case 'ai':
        return tr('match_ai');
      case 'new':
        return tr('match_new');
    }
    return null;
  }

  Widget _lineCard(InvoiceDetail d, int i, bool editable) {
    final l = _lines[i];
    final all = {for (final r in [...d.requests, ...d.candidates]) r.id: r};
    final match = _matchLabel(l.matchSource);
    void changed(VoidCallback f) => setState(() { f(); _dirty = true; });

    Widget numField(String label, double? value, void Function(double?) set) => Expanded(
          child: TextFormField(
            key: ValueKey('${identityHashCode(l)}-$label-${_d.hashCode}'),
            initialValue: _numText(value),
            enabled: editable,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: label, isDense: true),
            onChanged: (v) => changed(() => set(_parse(v))),
          ),
        );

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: l.isPart ? AppColors.surface : AppColors.divider,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text('${pNum(i + 1)}.', style: const TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(width: 8),
              Expanded(
                child: TextFormField(
                  key: ValueKey('${identityHashCode(l)}-desc-${_d.hashCode}'),
                  initialValue: l.description,
                  enabled: editable,
                  decoration: InputDecoration(labelText: tr('line_desc'), isDense: true),
                  onChanged: (v) => changed(() => l.description = v),
                ),
              ),
              if (editable)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: tr('delete'),
                  icon: const Icon(Icons.delete_outline, size: 18),
                  onPressed: () => changed(() => _lines.removeAt(i)),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(
              child: TextFormField(
                key: ValueKey('${identityHashCode(l)}-pn-${_d.hashCode}'),
                initialValue: l.partNo ?? '',
                enabled: editable,
                textDirection: TextDirection.ltr,
                decoration: InputDecoration(labelText: tr('part_no'), isDense: true),
                onChanged: (v) => changed(() => l.partNo = v.trim().isEmpty ? null : v.trim()),
              ),
            ),
            const SizedBox(width: 8),
            numField(tr('quantity'), l.quantity, (v) => l.quantity = v),
          ]),
          const SizedBox(height: 6),
          Row(children: [
            numField(tr('unit_price'), l.unitPrice, (v) => l.unitPrice = v),
            const SizedBox(width: 8),
            numField(tr('line_total'), l.lineTotal, (v) => l.lineTotal = v),
          ]),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: l.isPart,
            title: Text(tr('is_part'), style: const TextStyle(fontSize: 13)),
            subtitle: l.isPart ? null : Text(tr('not_part_hint'), style: const TextStyle(fontSize: 11.5)),
            onChanged: editable ? (v) => changed(() => l.isPart = v) : null,
          ),
          if (l.isPart) ...[
            DropdownButtonFormField<String?>(
              value: _requestIds.contains(l.requestId) ? l.requestId : null,
              isExpanded: true,
              decoration: InputDecoration(labelText: tr('line_request'), isDense: true),
              items: [
                DropdownMenuItem<String?>(value: null, child: Text(tr('no_request_extra'))),
                for (final id in _requestIds)
                  DropdownMenuItem<String?>(value: id, child: Text('#${pNum(id)} ${all[id]?.title ?? ''}', overflow: TextOverflow.ellipsis)),
              ],
              onChanged: editable ? (v) => changed(() => l.requestId = v) : null,
            ),
            const SizedBox(height: 6),
            DropdownButtonFormField<String?>(
              value: d.items.any((it) => it.id == l.itemId) ? l.itemId : null,
              isExpanded: true,
              decoration: InputDecoration(labelText: tr('line_item'), helperText: match, isDense: true),
              items: [
                DropdownMenuItem<String?>(value: null, child: Text('+ ${tr('new_item')}')),
                for (final it in d.items) DropdownMenuItem<String?>(value: it.id, child: Text(it.label, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: editable
                  ? (v) => changed(() {
                        l.itemId = v;
                        if (v == null && (l.newItemName ?? '').isEmpty) l.newItemName = l.description;
                      })
                  : null,
            ),
            if (l.itemId == null) ...[
              const SizedBox(height: 6),
              TextFormField(
                key: ValueKey('${identityHashCode(l)}-new-${_d.hashCode}-${l.itemId}'),
                initialValue: l.newItemName ?? l.description,
                enabled: editable,
                decoration: InputDecoration(labelText: tr('new_item_name'), isDense: true),
                onChanged: (v) => changed(() => l.newItemName = v),
              ),
            ],
          ],
        ],
      ),
    );
  }
}
