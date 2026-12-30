import 'dart:math';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/inventory.dart';
import '../../models/maintenance_report.dart';
import '../../models/stock_issue.dart';
import '../../services/api_client.dart';
import '../../services/app_state.dart';
import '../../services/arabic_format.dart';
import '../../theme/app_theme.dart';
import '../../widgets/part_thumb.dart';
import '../../widgets/common.dart';
import 'stock_issue_picker_screen.dart';

/// سند صرف جديد: المستلم، ثم كل الأصناف (استهلاكية، عهدة، طلبات)، ثم زر واحد.
/// [items] أصناف محددة مسبقًا من القائمة.
Future<void> openStockIssueForm(BuildContext context, {Iterable<String> items = const []}) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => StockIssueFormScreen(items: items.toList())));

class StockIssueFormScreen extends StatefulWidget {
  final List<String> items;
  const StockIssueFormScreen({super.key, this.items = const []});

  @override
  State<StockIssueFormScreen> createState() => _StockIssueFormScreenState();
}

class _StockIssueFormScreenState extends State<StockIssueFormScreen> {
  static const _other = '';
  final _draft = IssueDraft();
  final _name = TextEditingController();
  final _notes = TextEditingController();
  // رقم ثابت لهذا السند: لو أُعيد الإرسال بعد انقطاع الشبكة لا يُصرف مرتين.
  final _ref = '${DateTime.now().microsecondsSinceEpoch}-${Random().nextInt(1 << 30)}';
  String? _technicianId; // null لم يُختر، '' شخص آخر
  String? _workOrderId;
  DateTime? _returnAt;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final state = context.read<AppState>();
    for (final id in widget.items) {
      if (state.inventoryItems.any((i) => i.id == id && i.quantity > 0)) _draft.stock[id] = 1;
    }
    Future.microtask(() {
      state.reloadPartRequests();
      state.reloadCustodyItems();
      state.reloadInventoryItems();
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _pick([int tab = 0]) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => StockIssuePickerScreen(draft: _draft, initialTab: tab)));
    if (mounted) setState(() {});
  }

  Future<void> _submit() async {
    final state = context.read<AppState>();
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final issue = await state.createStockIssue({
        if (_technicianId != _other) 'technicianId': _technicianId else 'recipientName': _name.text.trim(),
        if (_workOrderId != null) 'workOrderId': _workOrderId,
        if (_notes.text.trim().isNotEmpty) 'notes': _notes.text.trim(),
        'clientRef': _ref,
        'lines': _draft.toLines(_returnAt),
      });
      navigator.pop();
      messenger.showSnackBar(SnackBar(content: Text('تم الصرف إلى ${issue.recipientName}، سند #${issue.id}')));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e is ApiException ? e.message : 'تعذّر الصرف: $e';
      });
      // الأرقام على الشاشة قد تكون قديمة: نحدّثها حتى يظهر المتوفر الفعلي.
      state.reloadInventoryItems();
      state.reloadPartRequests();
      state.reloadCustodyItems();
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    if (!_saving) _draft.prune(state.inventoryItems, state.custodyItems, state.partRequests);
    final openOrders = state.maintenanceReports.where((r) => r.status != MaintenanceStatus.completed).toList();
    final pending = state.partRequests.where((r) => r.status == PartRequestStatus.pendingIssue).length;
    final hasRecipient = _technicianId != null && (_technicianId != _other || _name.text.trim().isNotEmpty);
    final ready = hasRecipient && _draft.count > 0 && !_saving;

    return Scaffold(
      appBar: AppBar(title: const Text('سند صرف', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18))),
      body: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: [
          _label('المستلم'),
          DropdownButtonFormField<String>(
            value: _technicianId,
            isExpanded: true,
            decoration: fieldDecoration(hint: 'اختر من يستلم'),
            items: [
              for (final t in state.technicians) DropdownMenuItem(value: t.id, child: Text(t.name)),
              const DropdownMenuItem(value: _other, child: Text('شخص آخر (اكتب اسمه)')),
            ],
            onChanged: _saving ? null : (v) => setState(() => _technicianId = v),
          ),
          if (_technicianId == _other) ...[
            const SizedBox(height: 8),
            TextField(controller: _name, decoration: fieldDecoration(hint: 'اسم المستلم'), onChanged: (_) => setState(() {})),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(child: _label('الأصناف${_draft.count == 0 ? '' : ' (${ArabicFormat.number(_draft.count)})'}')),
              if (pending > 0)
                TextButton(
                  style: TextButton.styleFrom(foregroundColor: AppColors.inventory),
                  onPressed: _saving ? null : () => _pick(2),
                  child: Text('طلبات بانتظار الصرف ${ArabicFormat.number(pending)}'),
                ),
            ],
          ),
          Container(
            decoration: BoxDecoration(color: AppColors.surface, border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(16)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final r in state.partRequests.where((r) => _draft.requests.contains(r.id)))
                  Builder(builder: (_) {
                    final item = state.inventoryItems.where((i) => i.id == r.itemId).firstOrNull;
                    final v = _draft.qtyOf(r);
                    // سقف الزيادة: رصيد الصنف بعد بقية السند. طلب بلا صنف مسجل لا يحده رصيد.
                    final max = item == null ? 9999 : item.quantity - _draft.takenByRequests(item.id, state.partRequests) + v - (_draft.stock[item.id] ?? 0);
                    return _line(
                      photos: requestPhotos(r, item),
                      title: r.itemName,
                      subtitle: 'طلب ${r.requestedBy} · المطلوب ${ArabicFormat.number(r.quantity)}${r.workOrderId == null ? '' : ' · البلاغ #${r.workOrderId}'}',
                      warn: v > max,
                      trailing: IssueStepper(
                        value: v,
                        max: max,
                        showMax: item != null,
                        onChanged: (n) => setState(() {
                          if (n <= 0) {
                            _draft.removeRequest(r.id);
                          } else if (n == r.quantity) {
                            _draft.requestQty.remove(r.id);
                          } else {
                            _draft.requestQty[r.id] = n;
                          }
                        }),
                      ),
                    );
                  }),
                for (final i in state.inventoryItems.where((i) => _draft.stock.containsKey(i.id)))
                  Builder(builder: (_) {
                    final max = i.quantity - _draft.takenByRequests(i.id, state.partRequests);
                    final v = _draft.stock[i.id]!;
                    return _line(
                      photos: i.allPhotos,
                      title: i.name,
                      subtitle: 'المتوفر ${ArabicFormat.number(i.quantity)} ${i.unit}',
                      warn: v > max,
                      trailing: IssueStepper(value: v, max: max, onChanged: (v) => setState(() => v <= 0 ? _draft.stock.remove(i.id) : _draft.stock[i.id] = v)),
                    );
                  }),
                for (final c in state.custodyItems.where((c) => _draft.tools.contains(c.id)))
                  _line(photos: const [], icon: Icons.handyman_outlined, title: c.name, subtitle: 'عهدة تُرجَع', trailing: _remove(() => _draft.tools.remove(c.id))),
                TextButton.icon(
                  style: TextButton.styleFrom(foregroundColor: AppColors.inventory, minimumSize: const Size.fromHeight(52)),
                  onPressed: _saving ? null : _pick,
                  icon: const Icon(Icons.add),
                  label: Text(_draft.count == 0 ? 'أضف الأصناف' : 'أضف صنفًا آخر'),
                ),
              ],
            ),
          ),
          if (_draft.tools.isNotEmpty) ...[
            const SizedBox(height: 16),
            _label('موعد إرجاع العهدة (اختياري)'),
            InkWell(
              borderRadius: BorderRadius.circular(13),
              onTap: () async {
                final now = DateTime.now();
                final d = await showDatePicker(context: context, initialDate: _returnAt ?? now.add(const Duration(days: 1)), firstDate: now, lastDate: now.add(const Duration(days: 365)));
                // نهاية اليوم المختار، حتى لا تظهر متأخرة من صباحه.
                if (d != null && mounted) setState(() => _returnAt = DateTime(d.year, d.month, d.day, 23, 59));
              },
              child: InputDecorator(
                decoration: fieldDecoration(),
                child: Row(
                  children: [
                    Expanded(child: Text(_returnAt == null ? 'بدون موعد' : ArabicFormat.date(_returnAt!))),
                    if (_returnAt != null) InkWell(onTap: () => setState(() => _returnAt = null), child: const Icon(Icons.close, size: 18)),
                  ],
                ),
              ),
            ),
          ],
          if (openOrders.isNotEmpty) ...[
            const SizedBox(height: 16),
            _label('لأي بلاغ؟ (اختياري)'),
            DropdownButtonFormField<String?>(
              value: openOrders.any((r) => r.id == _workOrderId) ? _workOrderId : null,
              isExpanded: true,
              decoration: fieldDecoration(),
              items: [
                const DropdownMenuItem<String?>(value: null, child: Text('استهلاك عام، بدون بلاغ')),
                for (final r in openOrders)
                  DropdownMenuItem<String?>(value: r.id, child: Text('#${r.id} ${r.equipment}: ${r.description.replaceAll(RegExp(r'\s+'), ' ')}', maxLines: 1, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: _saving ? null : (v) => setState(() => _workOrderId = v),
            ),
          ],
          const SizedBox(height: 16),
          _label('ملاحظة (اختياري)'),
          TextField(controller: _notes, minLines: 1, maxLines: 3, decoration: fieldDecoration()),
        ],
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
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: AppColors.inventory, minimumSize: const Size.fromHeight(50)),
                onPressed: ready ? _submit : null,
                child: _saving
                    ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: AppColors.inventory))
                    : Text(_draft.count == 0
                        ? 'أضف الأصناف أولًا'
                        : !hasRecipient
                            ? 'اختر المستلم أولًا'
                            : 'اصرف الكل (${ArabicFormat.number(_draft.count)})'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _label(String t) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(t, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
      );

  Widget _remove(VoidCallback run) => IconButton(tooltip: 'إزالة من السند', icon: const Icon(Icons.close, size: 20, color: AppColors.textMuted), onPressed: _saving ? null : () => setState(run));

  Widget _line({required List<String> photos, IconData icon = Icons.inventory_2_outlined, required String title, required String subtitle, required Widget trailing, bool warn = false}) => Container(
        padding: const EdgeInsetsDirectional.fromSTEB(10, 6, 4, 6),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.divider))),
        child: Row(
          children: [
            PartThumb(urls: photos, size: 44, icon: icon),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                  Text(subtitle, style: TextStyle(fontSize: 12, color: warn ? const Color(0xFFB3261E) : AppColors.textMuted)),
                ],
              ),
            ),
            trailing,
          ],
        ),
      );
}
