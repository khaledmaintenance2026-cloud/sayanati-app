import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/inventory.dart';
import '../../models/stock_issue.dart';
import '../../services/app_state.dart';
import '../../services/arabic_format.dart';
import '../../theme/app_theme.dart';
import '../../widgets/part_thumb.dart';
import '../reference/reference_service.dart' show normalize, searchWords;

/// اختيار محتوى سند الصرف: كل ما يُختار يُضاف للسند مباشرة، ثم «تم».
class StockIssuePickerScreen extends StatefulWidget {
  final IssueDraft draft;
  final int initialTab; // 0 المخزون، 1 العهدة، 2 الطلبات
  const StockIssuePickerScreen({super.key, required this.draft, this.initialTab = 0});

  @override
  State<StockIssuePickerScreen> createState() => _StockIssuePickerScreenState();
}

class _StockIssuePickerScreenState extends State<StockIssuePickerScreen> {
  final _search = TextEditingController();

  IssueDraft get _draft => widget.draft;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _match(String text) => searchWords(_search.text).every(normalize(text).contains);

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final pending = state.partRequests.where((r) => r.status == PartRequestStatus.pendingIssue).toList();
    final tools = state.custodyItems.where((c) => !c.isAssigned).toList();
    final machines = {for (final p in state.inventoryPlaces) p.id: p.name};

    final items = state.inventoryItems.where((i) => _match('${i.searchText} ${machines[i.machineId] ?? ''}')).toList()
      ..sort((a, b) => (a.quantity > 0 ? 0 : 1).compareTo(b.quantity > 0 ? 0 : 1));
    final shownTools = tools.where((c) => _match('${c.name} ${c.code ?? ''} ${c.category ?? ''}')).toList();
    final shownRequests = pending.where((r) => _match('${r.itemName} ${r.requestedBy} ${r.workOrderId ?? ''} ${r.workOrderWhere}')).toList();

    Widget list(int count, String empty, Widget Function(int) row) => count == 0
        ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(empty, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.textMuted))))
        : ListView.separated(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            itemCount: count,
            separatorBuilder: (_, __) => const Divider(height: 1, color: AppColors.divider),
            itemBuilder: (_, i) => row(i),
          );

    return DefaultTabController(
      length: 3,
      initialIndex: widget.initialTab,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('أضف للسند', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
          bottom: TabBar(
            labelColor: AppColors.inventory,
            indicatorColor: AppColors.inventory,
            tabs: [
              const Tab(text: 'المخزون'),
              const Tab(text: 'العهدة'),
              Tab(text: pending.isEmpty ? 'الطلبات' : 'الطلبات ${ArabicFormat.number(pending.length)}'),
            ],
          ),
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: TextField(
                controller: _search,
                textInputAction: TextInputAction.search,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: 'ابحث بالاسم أو رقم القطعة أو المكينة',
                  prefixIcon: const Icon(Icons.search, size: 20),
                  suffixIcon: _search.text.isEmpty ? null : IconButton(tooltip: 'مسح', icon: const Icon(Icons.close, size: 20), onPressed: () => setState(_search.clear)),
                  filled: true,
                  fillColor: AppColors.surface,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: const BorderSide(color: AppColors.border)),
                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: const BorderSide(color: AppColors.border)),
                ),
              ),
            ),
            Expanded(
              child: TabBarView(
                children: [
                  list(items.length, 'لا توجد قطعة بهذا الاسم', (n) {
                    final i = items[n];
                    final max = i.quantity - _draft.takenByRequests(i.id, state.partRequests);
                    final sub = [if (machines[i.machineId] != null) machines[i.machineId]!, if (i.partNo != null) '#${i.partNo}'].join(' · ');
                    return _Row(
                      thumb: PartThumb(urls: i.allPhotos, size: 52),
                      title: i.name,
                      subtitle: '${i.quantity > 0 ? 'المتوفر ${ArabicFormat.number(i.quantity)} ${i.unit}' : 'غير متوفر'}${sub.isEmpty ? '' : ' · $sub'}',
                      muted: i.quantity <= 0,
                      trailing: IssueStepper(
                        value: _draft.stock[i.id] ?? 0,
                        max: max,
                        onChanged: (v) => setState(() => v <= 0 ? _draft.stock.remove(i.id) : _draft.stock[i.id] = v),
                      ),
                    );
                  }),
                  list(shownTools.length, tools.isEmpty ? 'كل العدد مُسلَّمة حاليًا' : 'لا توجد عدة بهذا الاسم', (n) {
                    final c = shownTools[n];
                    final on = _draft.tools.contains(c.id);
                    void toggle() => setState(() => on ? _draft.tools.remove(c.id) : _draft.tools.add(c.id));
                    return _Row(thumb: const PartThumb(urls: [], size: 52, icon: Icons.handyman_outlined), title: c.name, subtitle: [c.category, c.code].whereType<String>().join(' · '), onTap: toggle, trailing: Checkbox(value: on, activeColor: AppColors.inventory, onChanged: (_) => toggle()));
                  }),
                  list(shownRequests.length, pending.isEmpty ? 'لا توجد طلبات بانتظار الصرف' : 'لا يوجد طلب بهذا الاسم', (n) {
                    final r = shownRequests[n];
                    final on = _draft.requests.contains(r.id);
                    InventoryItem? item;
                    for (final i in state.inventoryItems) {
                      if (i.id == r.itemId) item = i;
                    }
                    // غير المختار الذي لا يكفي رصيده لا يُختار، حتى لا يُرفض السند كله.
                    final used = item == null ? 0 : _draft.takenByRequests(item.id, state.partRequests) + (_draft.stock[item.id] ?? 0);
                    final n2 = on ? _draft.qtyOf(r) : r.quantity;
                    final short = item != null && !on && item.quantity - used < r.quantity;
                    void toggle() => setState(() => on ? _draft.removeRequest(r.id) : _draft.requests.add(r.id));
                    return _Row(
                      thumb: PartThumb(urls: requestPhotos(r, item), size: 52),
                      title: '${r.itemName} × ${ArabicFormat.number(n2)}',
                      subtitle: [
                        r.requestedBy,
                        if (r.workOrderId != null) 'البلاغ #${r.workOrderId}${r.workOrderWhere.isEmpty ? '' : ' ${r.workOrderWhere}'}',
                        if (short) 'الرصيد لا يكفي (${ArabicFormat.number(item.quantity)})',
                      ].join(' · '),
                      muted: short,
                      onTap: short ? null : toggle,
                      trailing: Checkbox(value: on, activeColor: AppColors.inventory, onChanged: short ? null : (_) => toggle()),
                    );
                  }),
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
              child: Text(_draft.count == 0 ? 'تم' : 'تم، في السند ${ArabicFormat.number(_draft.count)}'),
            ),
          ),
        ),
      ),
    );
  }
}

/// صور الطلب نفسه، وإلا صور صنفه في المخزون.
List<String> requestPhotos(PartRequest r, InventoryItem? item) => r.photos.isNotEmpty ? r.photos : (item?.allPhotos ?? const []);

class _Row extends StatelessWidget {
  final Widget thumb;
  final String title;
  final String subtitle;
  final Widget trailing;
  final bool muted;
  final VoidCallback? onTap;
  const _Row({required this.thumb, required this.title, required this.subtitle, required this.trailing, this.muted = false, this.onTap});

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: [
              thumb,
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: muted ? AppColors.textMuted : AppColors.textPrimary)),
                    if (subtitle.isNotEmpty) Text(subtitle, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              trailing,
            ],
          ),
        ),
      );
}

/// زر + و − مع إدخال الرقم مباشرة بالضغط عليه.
class IssueStepper extends StatelessWidget {
  final int value;
  final int max;
  final ValueChanged<int> onChanged;

  /// false عندما لا يحد الرصيد من الكمية (طلب قطعة): [max] هنا سقف للكتابة فقط.
  final bool showMax;
  const IssueStepper({super.key, required this.value, required this.max, required this.onChanged, this.showMax = true});

  Future<void> _type(BuildContext context) async {
    final ctrl = TextEditingController(text: '$value')..selection = TextSelection(baseOffset: 0, extentOffset: '$value'.length);
    final v = await showDialog<int>(
      context: context,
      builder: (ctx) {
        void done() {
          // الكيبورد العربي يكتب ٠-٩.
          final t = ctrl.text.replaceAllMapped(RegExp('[٠-٩]'), (m) => '${m[0]!.codeUnitAt(0) - 0x660}').trim();
          Navigator.of(ctx).pop(int.tryParse(t));
        }

        return AlertDialog(
          title: Text(showMax ? 'الكمية (المتوفر ${ArabicFormat.number(max)})' : 'الكمية', style: const TextStyle(fontSize: 16)),
          content: TextField(controller: ctrl, autofocus: true, keyboardType: TextInputType.number, onSubmitted: (_) => done()),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('إلغاء')),
            FilledButton(style: FilledButton.styleFrom(backgroundColor: AppColors.inventory), onPressed: done, child: const Text('تم')),
          ],
        );
      },
    );
    if (v != null) onChanged(v.clamp(0, max < 0 ? 0 : max));
  }

  @override
  Widget build(BuildContext context) {
    final add = IconButton(
      tooltip: 'زيادة',
      onPressed: value < max ? () => onChanged(value + 1) : null,
      icon: Icon(value == 0 ? Icons.add_circle_outline : Icons.add_circle, color: value < max ? AppColors.inventory : AppColors.textFaint),
    );
    if (value == 0) return add;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(tooltip: 'إنقاص', onPressed: () => onChanged(value - 1), icon: const Icon(Icons.remove_circle_outline, color: AppColors.inventory)),
        InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => _type(context),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 32, minHeight: 40),
            child: Center(widthFactor: 1, child: Text(ArabicFormat.number(value), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold))),
          ),
        ),
        add,
      ],
    );
  }
}
