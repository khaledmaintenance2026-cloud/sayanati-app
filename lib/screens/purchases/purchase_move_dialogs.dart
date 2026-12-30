import 'dart:convert';

import 'package:flutter/material.dart';

import '../../services/api_client.dart';
import '../../theme/app_theme.dart';
import 'purchase_invoice_screen.dart';
import 'purchase_invoices_service.dart';
import 'purchases_service.dart';
import 'purchases_strings.dart';

/// يجمع ما يحتاجه السيرفر قبل نقل الكرت إلى [to] (راجع PATCH /api/purchases/:id/move):
///  - الرجوع لعمود سابق: سبب إلزامي.
///  - «تم طلب القطعة في ورشة التصنيع» (أو بعده بلا مورّد): المورّد، والفاتورة (صورة أو
///    PDF)، والتكلفة، وتاريخ الوصول المتوقع. الفاتورة لا تُرسل مع النقل: يأخذها
///    [takeMoveInvoice] ويرفعها [uploadMoveInvoice] بعد نجاحه.
///  - «تم التحقق»: نجحت / مرفوضة + ملاحظة، وخيار إضافة الكمية للمخزون.
/// يرجع null لو ألغى المستخدم، وإلا جسم الطلب (بدون status).
Future<Map<String, dynamic>?> collectMoveDetails(
  BuildContext context, {
  required PurchaseRequest card,
  required String to,
  required PurchasesMeta meta,
}) async {
  final body = <String, dynamic>{};
  final fromIdx = kPurchaseStatuses.indexOf(card.status);
  final toIdx = kPurchaseStatuses.indexOf(to);
  if (toIdx == fromIdx) return body; // ترتيب داخل نفس العمود

  if (toIdx < fromIdx) {
    final reason = await _askText(context, title: to == 'requested' && card.status == 'verified' ? tr('reopen') : tr('reason_back'), label: tr('reason_back'));
    if (reason == null || !context.mounted) return null;
    body['note'] = reason;
    return body;
  }

  final needsSupplierStep = to == 'ordered' || (toIdx > kPurchaseStatuses.indexOf('ordered') && card.supplierId == null);
  if (needsSupplierStep) {
    final order = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _OrderDialog(card: card, meta: meta),
    );
    if (order == null || !context.mounted) return null;
    body.addAll(order);
  }

  if (to == 'verified') {
    final verify = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _VerifyDialog(card: card),
    );
    if (verify == null) return null;
    body.addAll(verify);
  }
  return body;
}

const _kInvoiceKey = '_invoice_file';

/// يخرج ملف الفاتورة من جسم النقل قبل إرساله للسيرفر.
String? takeMoveInvoice(Map<String, dynamic> body) => body.remove(_kInvoiceKey) as String?;

/// يرفع الفاتورة المرفقة في نافذة الطلب بعد انتقال الكرت (السيرفر لا يقبلها قبله).
/// يرجع نص الرسالة للمستخدم؛ فشل الرفع لا يلغي النقل.
Future<String> uploadMoveInvoice(String requestId, String file) async {
  try {
    await PurchaseInvoicesService.instance.upload(fileDataUrl: file, requestIds: [requestId]);
    return tr('invoice_uploaded_ok');
  } catch (e) {
    return '${tr('invoice_upload_failed')}${e is ApiException ? ' (${e.message})' : ''}';
  }
}

Future<String?> _askText(BuildContext context, {required String title, required String label}) {
  final ctrl = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (ctx) => Directionality(
      textDirection: PurchasesLang.direction,
      child: StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(title),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            maxLines: 3,
            onChanged: (_) => setLocal(() {}),
            decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(tr('cancel'))),
            FilledButton(
              onPressed: ctrl.text.trim().isEmpty ? null : () => Navigator.of(ctx).pop(ctrl.text.trim()),
              child: Text(tr('confirm')),
            ),
          ],
        ),
      ),
    ),
  );
}

String _isoDay(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

class _OrderDialog extends StatefulWidget {
  final PurchaseRequest card;
  final PurchasesMeta meta;
  const _OrderDialog({required this.card, required this.meta});

  @override
  State<_OrderDialog> createState() => _OrderDialogState();
}

class _OrderDialogState extends State<_OrderDialog> {
  String? _supplierId;
  bool _newSupplier = false;
  final _supplierName = TextEditingController();
  late final TextEditingController _cost;
  DateTime? _expected;
  String? _invoice;
  bool _canInvoice = false;

  @override
  void initState() {
    super.initState();
    _supplierId = widget.card.supplierId;
    _newSupplier = widget.meta.suppliers.isEmpty;
    _cost = TextEditingController(text: widget.card.cost?.toString() ?? '');
    _expected = widget.card.expectedArrival;
    PurchaseInvoicesService.instance.fetchMeta().then((m) {
      if (mounted) setState(() => _canInvoice = m.$1);
    });
  }

  @override
  void dispose() {
    _supplierName.dispose();
    _cost.dispose();
    super.dispose();
  }

  Widget _invoiceField() {
    final file = _invoice;
    if (file == null) {
      return OutlinedButton.icon(
        icon: const Icon(Icons.receipt_long_outlined, size: 18),
        label: Text(tr('invoice_attach_here'), textAlign: TextAlign.center),
        onPressed: () async {
          final f = await pickInvoiceFile(context);
          if (f != null && mounted) setState(() => _invoice = f);
        },
      );
    }
    final isPdf = file.startsWith('data:application/pdf');
    return Container(
      padding: const EdgeInsetsDirectional.only(start: 10),
      decoration: BoxDecoration(border: Border.all(color: AppColors.successText), borderRadius: BorderRadius.circular(8)),
      child: Row(
        children: [
          if (isPdf)
            const Icon(Icons.picture_as_pdf_outlined, color: AppColors.successText)
          else
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: Image.memory(base64Decode(file.substring(file.indexOf(',') + 1)), width: 36, height: 36, fit: BoxFit.cover, gaplessPlayback: true),
            ),
          const SizedBox(width: 10),
          Expanded(child: Text(tr(isPdf ? 'invoice_attached_pdf' : 'invoice_attached_image'), style: const TextStyle(fontWeight: FontWeight.w600))),
          IconButton(tooltip: tr('invoice_remove'), icon: const Icon(Icons.close, size: 20), onPressed: () => setState(() => _invoice = null)),
        ],
      ),
    );
  }

  bool get _valid => _newSupplier ? _supplierName.text.trim().isNotEmpty : _supplierId != null;

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: PurchasesLang.direction,
      child: AlertDialog(
        title: Text(tr('order_title')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(widget.card.title, style: const TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              if (!_newSupplier)
                DropdownButtonFormField<String>(
                  value: widget.meta.suppliers.any((s) => s.id == _supplierId) ? _supplierId : null,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: tr('supplier'), border: const OutlineInputBorder()),
                  items: [
                    for (final s in widget.meta.suppliers) DropdownMenuItem(value: s.id, child: Text(s.label, overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: (v) => setState(() => _supplierId = v),
                )
              else
                TextField(
                  controller: _supplierName,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(labelText: tr('supplier_name'), border: const OutlineInputBorder()),
                ),
              if (widget.meta.suppliers.isNotEmpty)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    onPressed: () => setState(() => _newSupplier = !_newSupplier),
                    icon: Icon(_newSupplier ? Icons.list : Icons.add, size: 18),
                    label: Text(_newSupplier ? tr('supplier') : tr('new_supplier')),
                  ),
                ),
              const SizedBox(height: 8),
              if (_canInvoice) ...[_invoiceField(), const SizedBox(height: 12)],
              TextField(
                controller: _cost,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: '${tr('cost')} (${tr('optional')})', border: const OutlineInputBorder()),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                icon: const Icon(Icons.event_outlined, size: 18),
                label: Text(_expected == null ? '${tr('expected_arrival')} (${tr('optional')})' : '${tr('expected_arrival')}: ${pDate(_expected!)}'),
                onPressed: () async {
                  final now = DateTime.now();
                  final d = await showDatePicker(
                    context: context,
                    initialDate: _expected ?? now.add(const Duration(days: 7)),
                    firstDate: now.subtract(const Duration(days: 365)),
                    lastDate: now.add(const Duration(days: 365 * 2)),
                  );
                  if (d != null) setState(() => _expected = d);
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('cancel'))),
          FilledButton(
            onPressed: !_valid
                ? null
                : () {
                    final out = <String, dynamic>{};
                    if (_newSupplier) {
                      out['supplier_name'] = _supplierName.text.trim();
                    } else {
                      out['supplier_id'] = _supplierId;
                    }
                    if (_invoice != null) out[_kInvoiceKey] = _invoice;
                    final cost = double.tryParse(_cost.text.trim().replaceAll(',', '.'));
                    if (_cost.text.trim().isNotEmpty && cost != null) out['cost'] = cost;
                    if (_expected != null) out['expected_arrival'] = _isoDay(_expected!);
                    Navigator.of(context).pop(out);
                  },
            child: Text(tr('confirm')),
          ),
        ],
      ),
    );
  }
}

class _VerifyDialog extends StatefulWidget {
  final PurchaseRequest card;
  const _VerifyDialog({required this.card});

  @override
  State<_VerifyDialog> createState() => _VerifyDialogState();
}

class _VerifyDialogState extends State<_VerifyDialog> {
  String? _result;
  final _notes = TextEditingController();
  bool _addToInventory = false;

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  bool get _canAddToInventory =>
      _result == 'passed' &&
      widget.card.inventoryItemId != null &&
      !widget.card.addedToInventory &&
      widget.card.quantity == widget.card.quantity.roundToDouble();

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: PurchasesLang.direction,
      child: AlertDialog(
        title: Text(tr('verify_title')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tr('verify_question')),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(child: _choice('passed', AppColors.successText, Icons.check_circle_outline)),
                  const SizedBox(width: 10),
                  Expanded(child: _choice('rejected', const Color(0xFFC62828), Icons.cancel_outlined)),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _notes,
                maxLines: 2,
                decoration: InputDecoration(labelText: '${tr('result_notes')} (${tr('optional')})', border: const OutlineInputBorder()),
              ),
              if (_canAddToInventory)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _addToInventory,
                  onChanged: (v) => setState(() => _addToInventory = v == true),
                  title: Text(tr('add_to_inventory')),
                  subtitle: Text('${widget.card.inventoryItemName ?? ''} +${pQty(widget.card.quantity)}'),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('cancel'))),
          FilledButton(
            onPressed: _result == null
                ? null
                : () => Navigator.of(context).pop(<String, dynamic>{
                      'result': _result,
                      'result_notes': _notes.text.trim(),
                      if (_canAddToInventory && _addToInventory) 'add_to_inventory': true,
                    }),
            child: Text(tr('confirm')),
          ),
        ],
      ),
    );
  }

  Widget _choice(String value, Color color, IconData icon) {
    final selected = _result == value;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => setState(() => _result = value),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          color: selected ? color.withOpacity(0.12) : AppColors.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: selected ? color : AppColors.border, width: selected ? 2 : 1),
        ),
        child: Column(
          children: [
            Icon(icon, color: color),
            const SizedBox(height: 4),
            Text(tr(value), style: TextStyle(fontWeight: FontWeight.bold, color: color)),
          ],
        ),
      ),
    );
  }
}

/// اعتماد الطلب أو رفضه (طلب خالد 2026-12-17: عبدالإله هائل أو محمد صلاح، يكفي واحد).
/// الاعتماد بملاحظة اختيارية، والرفض بسبب إلزامي (يحذف الطلب من اللوحة ويبلغ رافعه).
/// يرجع true لو تم.
/// اختيار المكلّف بالشراء من ورقة سفلية. يحفظ مباشرة ويرجع true لو تغيّر.
Future<bool> pickPurchaseAssignee(BuildContext context, PurchaseRequest card, PurchasesMeta meta) async {
  final id = await showModalBottomSheet<String>(
    context: context,
    builder: (ctx) => Directionality(
      textDirection: PurchasesLang.direction,
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text(tr('assign_title'), style: const TextStyle(fontWeight: FontWeight.bold)), subtitle: Text(card.title)),
            for (final a in meta.assignees)
              ListTile(
                leading: const Icon(Icons.person_outline),
                title: Text(a.label),
                trailing: card.assignedToUser == a.id ? const Icon(Icons.check, color: AppColors.successText) : null,
                onTap: () => Navigator.of(ctx).pop(a.id),
              ),
          ],
        ),
      ),
    ),
  );
  if (id == null || id == card.assignedToUser || !context.mounted) return false;
  final messenger = ScaffoldMessenger.of(context);
  try {
    await PurchasesService.instance.update(card.id, {'assigned_to_user': id});
    messenger.showSnackBar(SnackBar(content: Text(tr('assign_done'))));
    return true;
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e is ApiException ? e.message : e.toString())));
    return false;
  }
}

Future<bool> approveOrRejectPurchase(BuildContext context, PurchaseRequest card, {required bool approve, List<PurchaseOption> assignees = const []}) async {
  String? assignee = card.assignedToUser;
  final ctrl = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => Directionality(
      textDirection: PurchasesLang.direction,
      child: StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(approve ? tr('pr_approve') : tr('pr_reject')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('${card.title} — ${approve ? tr('pr_approve_confirm') : tr('pr_reject_confirm')}', style: const TextStyle(fontSize: 13.5)),
              const SizedBox(height: 12),
              if (approve && assignees.isNotEmpty) ...[
                Text('${tr('assignee')} (${tr('optional')})', style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted)),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final a in assignees)
                      ChoiceChip(label: Text(a.label), selected: assignee == a.id, onSelected: (_) => setLocal(() => assignee = a.id)),
                  ],
                ),
                const SizedBox(height: 12),
              ],
              TextField(
                controller: ctrl,
                autofocus: !approve,
                maxLines: 2,
                onChanged: (_) => setLocal(() {}),
                decoration: InputDecoration(labelText: approve ? tr('pr_approve_note') : tr('pr_reject_reason'), border: const OutlineInputBorder()),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(tr('cancel'))),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: approve ? AppColors.successText : const Color(0xFFC62828)),
              onPressed: approve || ctrl.text.trim().isNotEmpty ? () => Navigator.of(ctx).pop(true) : null,
              child: Text(approve ? tr('pr_approve') : tr('pr_reject')),
            ),
          ],
        ),
      ),
    ),
  );
  final note = ctrl.text.trim();
  ctrl.dispose();
  if (ok != true || !context.mounted) return false;
  try {
    if (approve) {
      await PurchasesService.instance.approve(card.id, note: note, assignee: assignee != card.assignedToUser ? assignee : null);
    } else {
      await PurchasesService.instance.reject(card.id, note);
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(approve ? tr('pr_approved_ok') : tr('pr_rejected_ok'))));
    }
    return true;
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e is ApiException ? e.message : e.toString())));
    }
    return false;
  }
}
