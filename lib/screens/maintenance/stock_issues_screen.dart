import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/stock_issue.dart';
import '../../services/api_client.dart';
import '../../services/app_state.dart';
import '../../services/arabic_format.dart';
import '../../services/auth_service.dart';
import '../../theme/app_theme.dart';
import 'stock_issue_form_screen.dart';
import 'stock_issue_picker_screen.dart';

/// سجل سندات الصرف، والإرجاع من السند نفسه. الفني يرى ما استلمه هو فقط (القيد على السيرفر).
class StockIssuesScreen extends StatefulWidget {
  const StockIssuesScreen({super.key});

  @override
  State<StockIssuesScreen> createState() => _StockIssuesScreenState();
}

class _StockIssuesScreenState extends State<StockIssuesScreen> {
  List<StockIssue>? _issues;
  String? _error;
  final _busy = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final list = await context.read<AppState>().fetchStockIssues();
      if (mounted) {
        setState(() {
          _issues = list;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e is ApiException ? e.message : '$e');
    }
  }

  Future<void> _return(StockIssue issue, StockIssueLine line) async {
    int qty = line.left;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(line.isCustody ? 'إرجاع العهدة' : 'إرجاع للمخزون', style: const TextStyle(fontSize: 17)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(line.itemName),
              if (line.kind == 'stock' && line.left > 1)
                Row(
                  children: [
                    const Expanded(child: Text('الكمية المرجعة')),
                    IssueStepper(value: qty, max: line.left, onChanged: (v) => setLocal(() => qty = v < 1 ? 1 : v)),
                  ],
                ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('إلغاء')),
            FilledButton(style: FilledButton.styleFrom(backgroundColor: AppColors.inventory), onPressed: () => Navigator.of(ctx).pop(true), child: const Text('إرجاع')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy.add(line.id));
    try {
      final updated = await context.read<AppState>().returnStockIssueLine(issue.id, line.id, quantity: line.kind == 'stock' ? qty : null);
      if (mounted) setState(() => _issues = [for (final i in _issues!) i.id == updated.id ? updated : i]);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e is ApiException ? e.message : 'تعذّر الإرجاع: $e')));
      await _load();
    } finally {
      if (mounted) setState(() => _busy.remove(line.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final role = context.watch<AuthService>().currentUser?.role ?? AppRole.maintenanceTechnician;
    final canManage = canManageInventory(role);
    final issues = _issues;
    return Scaffold(
      appBar: AppBar(title: const Text('سندات الصرف', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18))),
      floatingActionButton: canManage
          ? FloatingActionButton.extended(
              backgroundColor: AppColors.inventory,
              foregroundColor: Colors.white,
              onPressed: () async {
                await openStockIssueForm(context);
                if (mounted) _load();
              },
              icon: const Icon(Icons.add),
              label: const Text('سند صرف'),
            )
          : null,
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
          children: [
            if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(_error!, style: const TextStyle(color: Color(0xFFB3261E)))),
            if (issues == null && _error == null) const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator())),
            if (issues != null && issues.isEmpty)
              Padding(
                padding: const EdgeInsets.all(40),
                child: Text(canManage ? 'لا توجد سندات بعد' : 'لم تستلم شيئًا بسند صرف بعد', textAlign: TextAlign.center, style: const TextStyle(color: AppColors.textMuted)),
              ),
            for (final s in issues ?? const <StockIssue>[]) Padding(padding: const EdgeInsets.only(bottom: 10), child: _card(s, canManage)),
          ],
        ),
      ),
    );
  }

  Widget _card(StockIssue s, bool canManage) => Container(
        padding: const EdgeInsetsDirectional.fromSTEB(14, 12, 6, 6),
        decoration: BoxDecoration(color: AppColors.surface, border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(16)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: Text(s.recipientName, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold))),
                Padding(padding: const EdgeInsetsDirectional.only(end: 8), child: Text('#${s.id}', style: const TextStyle(fontSize: 13, color: AppColors.textMuted))),
              ],
            ),
            Text('${ArabicFormat.dateTime(s.createdAt)} · صرفها ${s.issuedBy}', style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
            if (s.workOrderId != null)
              Text('البلاغ #${s.workOrderId}${s.workOrderDescription == null ? '' : ': ${s.workOrderDescription}'}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
            if (s.notes != null) Text(s.notes!, style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
            const SizedBox(height: 6),
            for (final l in s.lines) _line(s, l, canManage),
          ],
        ),
      );

  Widget _line(StockIssue s, StockIssueLine l, bool canManage) {
    final late = l.isCustody && !l.returned && l.expectedReturnAt != null && l.expectedReturnAt!.isBefore(DateTime.now());
    final note = l.returned
        ? 'أُرجع'
        : l.returnedQuantity > 0
            ? 'أُرجع منها ${ArabicFormat.number(l.returnedQuantity)}'
            : l.isCustody
                ? (l.expectedReturnAt == null ? 'عهدة' : 'عهدة حتى ${ArabicFormat.date(l.expectedReturnAt!)}${late ? '، متأخرة' : ''}')
                : (l.kind == 'request' && l.workOrderId != null ? 'البلاغ #${l.workOrderId}' : null);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l.isCustody ? l.itemName : '${l.itemName} × ${ArabicFormat.number(l.quantity)}', style: TextStyle(fontSize: 13.5, color: l.returned ? AppColors.textMuted : AppColors.textPrimary)),
                if (note != null) Text(note, style: TextStyle(fontSize: 11.5, color: late ? const Color(0xFFB3261E) : AppColors.textMuted)),
              ],
            ),
          ),
          if (_busy.contains(l.id))
            const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)))
          else if (canManage && !l.returned)
            TextButton(style: TextButton.styleFrom(foregroundColor: AppColors.inventory), onPressed: () => _return(s, l), child: const Text('إرجاع')),
        ],
      ),
    );
  }
}
