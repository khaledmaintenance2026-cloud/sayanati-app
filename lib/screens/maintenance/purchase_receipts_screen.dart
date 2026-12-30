import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/inventory.dart';
import '../../models/purchase_receipt.dart';
import '../../services/api_client.dart';
import '../../services/app_state.dart';
import '../../services/arabic_format.dart';
import '../../theme/app_theme.dart';
import '../../widgets/part_thumb.dart';
import '../reference/reference_service.dart' show normalize, searchWords;
import 'stock_issue_picker_screen.dart' show IssueStepper;

/// استلام المشتريات في المخزون: كل طلب معتمد لم يدخل المخزون بعد. الاستلام يضيف الكمية
/// للرصيد وينقل كرت المشتريات إلى «وصلت القطعة لورشة الصيانة» (routes/purchaseReceipts.js).
class PurchaseReceiptsScreen extends StatefulWidget {
  const PurchaseReceiptsScreen({super.key});

  @override
  State<PurchaseReceiptsScreen> createState() => _PurchaseReceiptsScreenState();
}

class _PurchaseReceiptsScreenState extends State<PurchaseReceiptsScreen> {
  List<PurchaseReceipt>? _list;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final list = await context.read<AppState>().fetchPurchaseReceipts();
      if (mounted) {
        setState(() {
          _list = list;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e is ApiException ? e.message : '$e');
    }
  }

  Future<void> _receive(PurchaseReceipt r) async {
    final msg = await showDialog<String>(context: context, builder: (_) => _ReceiveDialog(receipt: r));
    if (msg == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final list = _list;
    return Scaffold(
      appBar: AppBar(title: const Text('استلام مشتريات', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18))),
      body: _error != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [Text(_error!, textAlign: TextAlign.center), TextButton(onPressed: _load, child: const Text('إعادة المحاولة'))],
              ),
            )
          : list == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _load,
                  child: list.isEmpty
                      ? ListView(padding: const EdgeInsets.all(48), children: const [Text('لا توجد مشتريات بانتظار الاستلام', textAlign: TextAlign.center, style: TextStyle(color: AppColors.textMuted))])
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                          itemCount: list.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 10),
                          itemBuilder: (_, i) => _card(list[i]),
                        ),
                ),
    );
  }

  Widget _card(PurchaseReceipt r) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.border)),
        child: Row(
          children: [
            PartThumb(urls: r.photos, size: 52),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${r.title} × ${r.quantityLabel}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5)),
                  const SizedBox(height: 2),
                  Text(
                    ['طلب مشتريات #${r.id}', if (r.requestedBy != null) r.requestedBy!, if (r.supplierName != null) r.supplierName!].join(' · '),
                    style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted),
                  ),
                  Text(r.stageLabel, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: r.status == 'arrived' ? AppColors.successText : AppColors.textSecondary)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(style: FilledButton.styleFrom(backgroundColor: AppColors.inventory), onPressed: () => _receive(r), child: const Text('استلام')),
          ],
        ),
      );
}

class _ReceiveDialog extends StatefulWidget {
  final PurchaseReceipt receipt;
  const _ReceiveDialog({required this.receipt});

  @override
  State<_ReceiveDialog> createState() => _ReceiveDialogState();
}

class _ReceiveDialogState extends State<_ReceiveDialog> {
  late final _name = TextEditingController(text: widget.receipt.title);
  late int _qty = widget.receipt.quantity.round() < 1 ? 1 : widget.receipt.quantity.round();
  InventoryItem? _item;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // المرتبط بالطلب، وإلا صنف بنفس الاسم.
    final title = normalize(widget.receipt.title);
    for (final i in context.read<AppState>().inventoryItems) {
      if (i.id == widget.receipt.itemId) {
        _item = i;
        break;
      }
      if (_item == null && normalize(i.name) == title) _item = i;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final item = await Navigator.of(context).push<InventoryItem>(MaterialPageRoute(builder: (_) => const _ItemPickScreen()));
    if (item != null && mounted) setState(() => _item = item);
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final msg = await context.read<AppState>().receivePurchase(widget.receipt.id, quantity: _qty, itemId: _item?.id, newItemName: _item == null ? _name.text.trim() : null);
      if (mounted) Navigator.of(context).pop(msg);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e is ApiException ? e.message : '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = _item;
    return AlertDialog(
      title: const Text('استلام في المخزون', style: TextStyle(fontSize: 17)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.receipt.title, style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Row(
              children: [
                const Expanded(child: Text('الكمية المستلمة')),
                IssueStepper(value: _qty, max: 99999, onChanged: (v) => setState(() => _qty = v < 1 ? 1 : v)),
              ],
            ),
            const SizedBox(height: 12),
            if (item != null) ...[
              Text('تُضاف إلى: ${item.name}', style: const TextStyle(fontWeight: FontWeight.w600)),
              Text('الرصيد الآن ${ArabicFormat.number(item.quantity)}، ويصير ${ArabicFormat.number(item.quantity + _qty)}', style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted)),
            ] else
              TextField(controller: _name, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'صنف جديد باسم', border: OutlineInputBorder())),
            Wrap(
              children: [
                TextButton(onPressed: _busy ? null : _pick, child: Text(item == null ? 'أو اختر صنفًا موجودًا' : 'تغيير الصنف')),
                if (item != null) TextButton(onPressed: _busy ? null : () => setState(() => _item = null), child: const Text('صنف جديد')),
              ],
            ),
            if (_error != null) Text(_error!, style: const TextStyle(color: Color(0xFFB3261E), fontSize: 13)),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(), child: const Text('إلغاء')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: AppColors.inventory),
          onPressed: _busy || (item == null && _name.text.trim().isEmpty) ? null : _save,
          child: Text(_busy ? 'جارٍ الاستلام…' : 'استلام'),
        ),
      ],
    );
  }
}

class _ItemPickScreen extends StatefulWidget {
  const _ItemPickScreen();

  @override
  State<_ItemPickScreen> createState() => _ItemPickScreenState();
}

class _ItemPickScreenState extends State<_ItemPickScreen> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final words = searchWords(_q);
    final items = context.watch<AppState>().inventoryItems.where((i) => words.every(normalize(i.searchText).contains)).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('اختر الصنف', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18))),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: TextField(
              autofocus: true,
              onChanged: (v) => setState(() => _q = v),
              decoration: const InputDecoration(hintText: 'ابحث بالاسم أو رقم القطعة', prefixIcon: Icon(Icons.search, size: 20), border: OutlineInputBorder()),
            ),
          ),
          Expanded(
            child: items.isEmpty
                ? const Center(child: Text('لا يوجد صنف بهذا الاسم', style: TextStyle(color: AppColors.textMuted)))
                : ListView.builder(
                    itemCount: items.length,
                    itemBuilder: (_, n) {
                      final i = items[n];
                      return ListTile(
                        leading: PartThumb(urls: i.allPhotos, size: 48),
                        title: Text(i.name),
                        subtitle: Text('الرصيد ${ArabicFormat.number(i.quantity)} ${i.unit}${i.partNo == null ? '' : ' · #${i.partNo}'}'),
                        onTap: () => Navigator.of(context).pop(i),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
