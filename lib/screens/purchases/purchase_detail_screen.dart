import 'package:flutter/material.dart';

import '../../services/api_client.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart' show PhotoThumbnailButton;
import 'purchase_form_screen.dart';
import 'purchase_invoice_screen.dart';
import 'purchase_invoices_service.dart';
import 'purchase_move_dialogs.dart';
import 'purchases_board.dart' show statusColor, kPurchasesColor, kPendingColor;
import 'purchases_service.dart';
import 'purchases_strings.dart';

/// تفاصيل طلب المشتريات: الصور، البيانات، أزرار النقل، والسجل الزمني لكل نقلة.
/// تُفتح من كرت اللوحة ومن إشعارات المشتريات (refId = رقم الطلب).
class PurchaseDetailScreen extends StatefulWidget {
  final String id;
  final PurchaseRequest? initial;
  const PurchaseDetailScreen({super.key, required this.id, this.initial});

  @override
  State<PurchaseDetailScreen> createState() => _PurchaseDetailScreenState();
}

class _PurchaseDetailScreenState extends State<PurchaseDetailScreen> {
  final _service = PurchasesService.instance;
  PurchaseRequest? _p;
  List<PurchaseEvent> _events = const [];
  PurchasesMeta? _meta;
  String? _error;
  bool _busy = false;
  /// رفع الفواتير ورؤيتها: قسم المشتريات والإدارة فقط (السيرفر يقرر).
  bool _canInvoices = false;

  @override
  void initState() {
    super.initState();
    _p = widget.initial;
    PurchasesLang.load();
    _load();
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait([
        _service.fetchOne(widget.id),
        _service.fetchMeta(),
        PurchaseInvoicesService.instance.fetchMeta(),
      ]);
      if (!mounted) return;
      final one = results[0] as (PurchaseRequest, List<PurchaseEvent>);
      setState(() {
        _p = one.$1;
        _events = one.$2;
        _meta = results[1] as PurchasesMeta;
        _canInvoices = (results[2] as (bool, bool)).$1;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  void _say(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> _move(String to) async {
    final p = _p;
    final meta = _meta;
    if (p == null || meta == null) return;
    final body = await collectMoveDetails(context, card: p, to: to, meta: meta);
    if (body == null) return;
    final invoice = takeMoveInvoice(body);
    body['status'] = to;
    body['from_status'] = p.status;
    setState(() => _busy = true);
    try {
      final added = await _service.move(p.id, body);
      if (added != null && mounted) _say(added);
      if (invoice != null) {
        final msg = await uploadMoveInvoice(p.id, invoice);
        if (mounted) _say(msg);
      }
      await _load();
    } on ApiException catch (e) {
      _say(e.statusCode == 409 ? tr('conflict') : e.message);
      if (e.statusCode == 409) await _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final p = _p;
    if (p == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: PurchasesLang.direction,
        child: AlertDialog(
          content: Text(tr('delete_confirm')),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(tr('cancel'))),
            TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(tr('delete'), style: const TextStyle(color: Color(0xFFC62828)))),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      await _service.remove(p.id);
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
    final p = _p;
    final meta = _meta;
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('details'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
        actions: [
          IconButton(onPressed: PurchasesLang.toggle, tooltip: tr('language'), icon: const Icon(Icons.translate)),
          if (p != null && meta?.canEdit == true)
            IconButton(
              tooltip: tr('edit'),
              icon: const Icon(Icons.edit_outlined),
              onPressed: () async {
                final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => PurchaseFormScreen(existing: p)));
                if (saved == true) _load();
              },
            ),
          if (p != null && meta?.canDelete == true)
            IconButton(tooltip: tr('delete'), icon: const Icon(Icons.delete_outline), onPressed: _delete),
        ],
      ),
      body: p == null
          ? Center(child: _error != null ? Text(_error!, style: const TextStyle(color: AppColors.textMuted)) : const CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                children: [
                  _header(p),
                  const SizedBox(height: 14),
                  if (p.photoUrls.isNotEmpty) ...[
                    for (final url in p.photoUrls) Padding(padding: const EdgeInsets.only(bottom: 8), child: PhotoThumbnailButton(url: url, height: 180)),
                    const SizedBox(height: 6),
                  ],
                  _infoCard(p),
                  const SizedBox(height: 14),
                  if (meta != null && meta.canEdit && !meta.ownOnly && meta.assignees.isNotEmpty && p.status != 'verified')
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton.icon(
                        onPressed: _busy
                            ? null
                            : () async {
                                if (await pickPurchaseAssignee(context, p, meta)) await _load();
                              },
                        icon: const Icon(Icons.person_outline, size: 18),
                        label: Text(p.assignedToUser == null ? tr('assign') : tr('assign_change')),
                      ),
                    ),
                  if (meta != null && meta.canApprove && p.awaitingApproval) _approvalActions(p),
                  if (meta != null && meta.canMove && !p.awaitingApproval) _actions(p, meta),
                  if (_canInvoices && p.status != 'requested') ...[
                    const SizedBox(height: 18),
                    PurchaseInvoicesSection(key: ValueKey('inv-${p.id}-${p.status}'), requestId: p.id, requestStatus: p.status, onChanged: _load),
                  ],
                  const SizedBox(height: 18),
                  Text(tr('history'), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  for (final e in _events) _eventTile(e),
                ],
              ),
            ),
    );
  }

  Widget _header(PurchaseRequest p) {
    final color = statusColor(p.status);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(p.title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            _pill('#${pNum(p.id)}', AppColors.textSecondary),
            _pill(statusLabel(p.status), color),
            if (p.awaitingApproval) _pill(tr('awaiting_approval'), kPendingColor),
            if (p.approvedByName != null) _pill('${tr('pr_approved_by')} ${p.approvedByName}', AppColors.successText),
            if (p.result != null) _pill(tr(p.result!), p.result == 'passed' ? AppColors.successText : const Color(0xFFC62828)),
            if (p.isUrgent) _pill(tr('urgent'), const Color(0xFFC62828)),
            if (p.overdue) _pill(tr('overdue'), const Color(0xFFB45309)),
            if (p.isDelayed) _pill(delayedLabel(p.daysInColumn), const Color(0xFFC62828)),
          ],
        ),
      ],
    );
  }

  Widget _pill(String text, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(color: color.withOpacity(0.10), borderRadius: BorderRadius.circular(8)),
        child: Text(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color)),
      );

  Widget _infoCard(PurchaseRequest p) {
    final rows = <(String, String)>[
      (tr('description'), p.description),
      (tr('quantity'), '${pQty(p.quantity)} ${p.unit}'),
      if (p.itemKind != null) (tr('item_kind'), tr('kind_${p.itemKind}')),
      if (p.equipmentName != null) (p.itemKind == 'machine_part' ? tr('machine') : tr('equipment'), p.equipmentName!),
      if (p.assignedToName != null) (tr('assignee'), p.assignedToName!),
      if (p.workOrderId != null) (tr('work_order'), '#${pNum(p.workOrderId!)}${p.workOrderDescription != null ? ' — ${p.workOrderDescription}' : ''}'),
      if (p.inventoryItemName != null) (tr('inventory_item'), p.inventoryItemName!),
      if (p.supplierName != null) (tr('supplier'), p.supplierName!),
      if (p.poNumber != null) (tr('po_number'), p.poNumber!),
      if (p.expectedArrival != null) (tr('expected_arrival'), pDate(p.expectedArrival!)),
      if (p.cost != null) (tr('cost'), pMoney(p.cost!)),
      if (p.neededBy != null) (tr('needed_by'), pDate(p.neededBy!)),
      if (p.resultNotes != null) (tr('result_notes'), p.resultNotes!),
      (tr('requested_by'), '${p.createdBy} — ${pDateTime(p.createdAt)}'),
    ];
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.border)),
      child: Column(
        children: [
          for (final r in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 120, child: Text(r.$1, style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted))),
                  Expanded(child: Text(r.$2, style: const TextStyle(fontSize: 13.5, color: AppColors.textPrimary))),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// اعتماد الطلب أو رفضه (عبدالإله أو محمد) — قبل أن يُطلب من ورشة التصنيع.
  Widget _approvalActions(PurchaseRequest p) {
    Future<void> decide(bool approve) async {
      setState(() => _busy = true);
      final done = await approveOrRejectPurchase(context, p, approve: approve, assignees: _meta?.assignees ?? const []);
      if (!mounted) return;
      setState(() => _busy = false);
      if (!done) return;
      if (approve) {
        await _load();
      } else {
        Navigator.of(context).pop(true);
      }
    }
    return Wrap(spacing: 10, runSpacing: 8, children: [
      FilledButton.icon(
        onPressed: _busy ? null : () => decide(true),
        style: FilledButton.styleFrom(backgroundColor: AppColors.successText),
        icon: const Icon(Icons.check, size: 18),
        label: Text(tr('pr_approve')),
      ),
      OutlinedButton.icon(
        onPressed: _busy ? null : () => decide(false),
        style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFFC62828)),
        icon: const Icon(Icons.close, size: 18),
        label: Text(tr('pr_reject')),
      ),
    ]);
  }

  Widget _actions(PurchaseRequest p, PurchasesMeta meta) {
    final idx = kPurchaseStatuses.indexOf(p.status);
    final buttons = <Widget>[];
    if (idx < kPurchaseStatuses.length - 1) {
      final next = kPurchaseStatuses[idx + 1];
      buttons.add(FilledButton.icon(
        onPressed: _busy ? null : () => _move(next),
        style: FilledButton.styleFrom(backgroundColor: statusColor(next) == AppColors.textSecondary ? kPurchasesColor : statusColor(next)),
        icon: const Icon(Icons.arrow_forward, size: 18),
        label: Text(statusLabel(next)),
      ));
    }
    if (p.status == 'verified' && p.result == 'rejected' && meta.canManage) {
      buttons.add(OutlinedButton.icon(onPressed: _busy ? null : () => _move('requested'), icon: const Icon(Icons.replay, size: 18), label: Text(tr('reopen'))));
    }
    buttons.add(OutlinedButton.icon(
      onPressed: _busy ? null : () => _moveMenu(p, meta),
      icon: const Icon(Icons.swap_horiz, size: 18),
      label: Text(tr('move_to')),
    ));
    return Wrap(spacing: 10, runSpacing: 8, children: buttons);
  }

  Future<void> _moveMenu(PurchaseRequest p, PurchasesMeta meta) async {
    final from = kPurchaseStatuses.indexOf(p.status);
    final to = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: PurchasesLang.direction,
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final s in kPurchaseStatuses)
                if (s != p.status && (kPurchaseStatuses.indexOf(s) > from || meta.canManage))
                  ListTile(
                    leading: Icon(Icons.circle, size: 12, color: statusColor(s)),
                    title: Text(statusLabel(s)),
                    onTap: () => Navigator.of(ctx).pop(s),
                  ),
            ],
          ),
        ),
      ),
    );
    if (to != null) await _move(to);
  }

  Widget _eventTile(PurchaseEvent e) {
    String what;
    switch (e.action) {
      case 'created':
        what = '${tr('ev_created')} — ${statusLabel(e.toStatus ?? 'requested')}';
        break;
      case 'moved':
      case 'moved_back':
      case 'reopened':
        what = '${tr('ev_${e.action}')}: ${statusLabel(e.fromStatus ?? '')} ← ${statusLabel(e.toStatus ?? '')}';
        if (PurchasesLang.isEn) what = '${tr('ev_${e.action}')}: ${statusLabel(e.fromStatus ?? '')} → ${statusLabel(e.toStatus ?? '')}';
        if (e.result != null) what += ' (${tr(e.result!)})';
        break;
      default:
        what = tr('ev_${e.action}');
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            margin: const EdgeInsets.only(top: 5),
            width: 9,
            height: 9,
            decoration: BoxDecoration(color: statusColor(e.toStatus ?? ''), shape: BoxShape.circle),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(what, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                if (e.note != null) Text(e.note!, style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
                Text('${e.byName} — ${pDateTime(e.at)}', style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
