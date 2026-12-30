import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/inventory.dart';
import '../../services/api_client.dart';
import '../../services/app_state.dart';
import '../../services/arabic_format.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../../widgets/part_thumb.dart';
import 'purchase_receipts_screen.dart';

/// تحليل المخزون (طلب خالد 2026-12-30): ما يحتاج إجراء أولًا، ثم الأكثر صرفًا والأقسام.
/// كل صف يفتح الصنف نفسه لتعديله. الأرقام من routes/inventoryAnalysis.js على السيرفر.
class InventoryAnalysisScreen extends StatefulWidget {
  final Future<void> Function(BuildContext context, InventoryItem item) onOpenItem;
  const InventoryAnalysisScreen({super.key, required this.onOpenItem});

  @override
  State<InventoryAnalysisScreen> createState() => _InventoryAnalysisScreenState();
}

class _InventoryAnalysisScreenState extends State<InventoryAnalysisScreen> {
  int _days = 90;
  Map<String, dynamic>? _data;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final days = _days;
    try {
      final d = await context.read<AppState>().fetchInventoryAnalysis(days);
      if (mounted && days == _days) {
        setState(() {
          _data = d;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e is ApiException ? e.message : '$e');
    }
  }

  List<Map<String, dynamic>> _rows(String key) => ((_data![key] as List?) ?? const []).whereType<Map<String, dynamic>>().toList();
  String _n(dynamic v) => ArabicFormat.number((v as num?)?.round() ?? 0);

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('تحليل المخزون', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18))),
        body: _data != null
            ? RefreshIndicator(onRefresh: _load, child: _body())
            : _error != null
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [Text(_error!, textAlign: TextAlign.center), TextButton(onPressed: _load, child: const Text('إعادة المحاولة'))],
                    ),
                  )
                : const Center(child: CircularProgressIndicator()),
      );

  Widget _body() {
    final t = _data!['totals'] as Map<String, dynamic>;
    final items = {for (final i in context.watch<AppState>().inventoryItems) i.id: i};
    final sections = _rows('sections');
    final biggest = sections.fold<num>(1, (m, s) => (s['items'] as num) > m ? s['items'] as num : m);

    Widget item(Map<String, dynamic> r, String sub) {
      final i = items['${r['id']}'];
      return _row(
        photos: i?.allPhotos ?? const [],
        title: '${r['name']}',
        sub: sub,
        onTap: i == null
            ? null
            : () async {
                await widget.onOpenItem(context, i);
                _load();
              },
      );
    }

    String stock(Map<String, dynamic> r) => r['quantity'] == 0 ? 'غير متوفر' : 'الرصيد ${_n(r['quantity'])} ${r['unit'] ?? ''}';

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      children: [
        Row(children: [
          KpiCard(value: _n(t['items']), label: 'صنف', valueColor: AppColors.inventory),
          const SizedBox(width: 10),
          KpiCard(value: _n(t['pieces']), label: 'إجمالي الكميات', valueColor: AppColors.inventory),
          const SizedBox(width: 10),
          KpiCard(value: _n(t['empty']), label: 'رصيده صفر', valueColor: const Color(0xFFB3261E)),
        ]),
        const SizedBox(height: 12),
        if ((t['no_min'] as num) > 0)
          InfoNote(
            text: '${_n(t['no_min'])} صنف بلا حد أدنى، فلا يظهر لها تنبيه «منخفضة». حدد الحد الأدنى للقطع المهمة من تعديل الصنف.',
            color: AppColors.warningText,
            icon: Icons.info_outline,
          ),
        _box('المطلوب أكثر من الرصيد', _rows('shortage'), (r) => item(r, '${stock(r)} · المطلوب ${_n(r['wanted'])}'), open: true),
        _box(
          'وصل من المشتريات ولم يدخل المخزون',
          _rows('notReceived'),
          (r) => _row(
            photos: const [],
            title: '${r['name']} × ${_n(r['quantity'])}',
            sub: 'طلب مشتريات #${r['id']}، اضغط للاستلام',
            onTap: () async {
              await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PurchaseReceiptsScreen()));
              _load();
            },
          ),
          open: true,
        ),
        _box(
          'رصيد قد يكون زائدًا',
          _rows('issuedOutside'),
          (r) => item(r, '${stock(r)} · طلب ${r['requested_by']} مسجل «تم الصرف» بعدد ${_n(r['issued'])} قبل دخولها المخزون'),
          open: true,
        ),
        _box('وصلت للحد الأدنى', _rows('low'), (r) => item(r, '${stock(r)} · الحد الأدنى ${_n(r['min_quantity'])}'), open: true),
        _box('قد تكون مكررة', _rows('similar'), (r) => item(r, '${stock(r)} · تشبه «${r['other_name']}»')),
        _box('رصيدها صفر', _rows('empty'), (r) => item(r, r['min_quantity'] == null ? 'غير متوفر' : 'غير متوفر · الحد الأدنى ${_n(r['min_quantity'])}'), total: t['empty'] as num),
        const SizedBox(height: 20),
        const Text('الأكثر صرفًا', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            for (final d in const {30: 'شهر', 90: '٣ أشهر', 365: 'سنة'}.entries)
              ChoiceChip(
                label: Text(d.value),
                selected: _days == d.key,
                onSelected: (_) {
                  setState(() => _days = d.key);
                  _load();
                },
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (_rows('used').isEmpty)
          const Text('لا يوجد صرف مسجل في هذه المدة', style: TextStyle(fontSize: 13, color: AppColors.textMuted))
        else
          _card([for (final r in _rows('used')) item(r, 'صُرف ${_n(r['used'])} · ${stock(r)}')]),
        const SizedBox(height: 20),
        const Text('الأصناف حسب القسم', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        _card([
          for (final s in sections)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Expanded(child: Text('${s['name']}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600))),
                    Text(
                      '${_n(s['items'])} صنف${(s['empty'] as num) > 0 ? '، منها ${_n(s['empty'])} صفر' : ''}',
                      style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted),
                    ),
                  ]),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(value: (s['items'] as num) / biggest, minHeight: 6, color: AppColors.inventory, backgroundColor: AppColors.border),
                  ),
                ],
              ),
            ),
        ]),
      ],
    );
  }

  Widget _card(List<Widget> children) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(color: AppColors.surface, border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(14)),
        child: Column(children: children),
      );

  /// قائمة تحتاج إجراء. الفارغة لا تظهر.
  Widget _box(String title, List<Map<String, dynamic>> rows, Widget Function(Map<String, dynamic>) row, {bool open = false, num? total}) => rows.isEmpty
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Material(
            color: AppColors.surface,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(side: const BorderSide(color: AppColors.border), borderRadius: BorderRadius.circular(14)),
            child: ExpansionTile(
              key: PageStorageKey(title),
              initiallyExpanded: open,
              shape: const Border(),
              tilePadding: const EdgeInsets.symmetric(horizontal: 12),
              childrenPadding: const EdgeInsets.symmetric(horizontal: 12),
              title: Text('$title (${_n(total ?? rows.length)})', style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold)),
              children: [for (final r in rows) row(r)],
            ),
          ),
        );

  Widget _row({required List<String> photos, required String title, required String sub, VoidCallback? onTap}) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: Row(
            children: [
              PartThumb(urls: photos, size: 44),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                    Text(sub, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                  ],
                ),
              ),
              if (onTap != null) const Icon(Icons.chevron_right, size: 20, color: AppColors.textMuted),
            ],
          ),
        ),
      );
}
