import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/inventory.dart';
import '../../services/app_state.dart';
import '../../services/arabic_format.dart';
import '../../services/auth_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';

/// اختيار من [pickInventoryPlace]: [place] فارغ = بلا قسم/مكينة.
class InventoryPlacePick {
  final InventoryPlace? place;
  const InventoryPlacePick(this.place);
}

/// نافذة اختيار نوع (مجمّع تحت مجموعته) أو مكينة. ترجع null لو أُغلقت بلا اختيار.
Future<InventoryPlacePick?> pickInventoryPlace(BuildContext context, {required bool machines, required String emptyLabel, String? currentId, bool markCurrent = true}) {
  final state = context.read<AppState>();
  bool usable(InventoryPlace p) => !p.hidden || p.id == currentId;
  Widget tile(BuildContext ctx, String name, InventoryPlace? p) => ListTile(
        dense: true,
        title: Text(name, style: const TextStyle(fontSize: 14)),
        trailing: markCurrent && p?.id == currentId ? const Icon(Icons.check, size: 18, color: AppColors.inventory) : null,
        onTap: () => Navigator.of(ctx).pop(InventoryPlacePick(p)),
      );
  return showModalBottomSheet<InventoryPlacePick>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: AppColors.background,
    builder: (ctx) => ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.75),
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(machines ? 'اختر المكينة' : 'اختر النوع', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          ),
          if (machines)
            for (final m in state.inventoryMachines.where(usable)) tile(ctx, m.name, m)
          else
            for (final g in state.inventoryGroups)
              if (state.inventoryTypesOf(g.id).isEmpty) ...[
                if (usable(g)) tile(ctx, g.name, g),
              ] else if (state.inventoryTypesOf(g.id).any(usable)) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 2),
                  child: Text(g.name, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: AppColors.inventory)),
                ),
                for (final t in state.inventoryTypesOf(g.id).where(usable)) tile(ctx, t.name, t),
              ],
          const Divider(),
          tile(ctx, emptyLabel, null),
        ],
      ),
    ),
  );
}

/// إدارة أقسام المخزون: إضافة وتسمية وترتيب ونقل وإخفاء وحذف الفارغ منها.
/// الحذف ممنوع على السيرفر لأي قسم فيه أصناف (يُخفى أو تُنقل أصنافه).
class InventoryPlacesScreen extends StatefulWidget {
  final bool showMachines;
  const InventoryPlacesScreen({super.key, this.showMachines = false});

  @override
  State<InventoryPlacesScreen> createState() => _InventoryPlacesScreenState();
}

class _InventoryPlacesScreenState extends State<InventoryPlacesScreen> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (mounted) context.read<AppState>().reloadInventoryPlaces();
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _askName(String title, {String initial = ''}) async {
    final ctrl = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title, style: const TextStyle(fontSize: 16)),
        content: TextField(controller: ctrl, autofocus: true, maxLength: 100, decoration: fieldDecoration(hint: 'الاسم'), onSubmitted: (v) => Navigator.of(ctx).pop(v.trim())),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('إلغاء')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()), child: const Text('حفظ')),
        ],
      ),
    );
  }

  Future<void> _add({required bool isMachine, InventoryPlace? group}) async {
    final state = context.read<AppState>();
    final name = await _askName(isMachine ? 'مكينة جديدة' : (group == null ? 'مجموعة جديدة' : 'نوع جديد في ${group.name}'));
    if (name == null || name.isEmpty) return;
    await _run(() => state.addInventoryPlace(name: name, isMachine: isMachine, parentId: group?.id));
  }

  Future<void> _rename(InventoryPlace p) async {
    final state = context.read<AppState>();
    final name = await _askName('تعديل الاسم', initial: p.name);
    if (name == null || name.isEmpty || name == p.name) return;
    await _run(() => state.updateInventoryPlace(p.id, {'name': name}));
  }

  Future<void> _changeGroup(InventoryPlace p) async {
    final state = context.read<AppState>();
    final id = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text('انقل «${p.name}» إلى', style: const TextStyle(fontSize: 16)),
        children: [
          for (final g in state.inventoryGroups.where((g) => g.id != p.parentId)) SimpleDialogOption(onPressed: () => Navigator.of(ctx).pop(g.id), child: Text(g.name)),
        ],
      ),
    );
    if (id != null) await _run(() => state.updateInventoryPlace(p.id, {'parentId': id}));
  }

  Future<void> _delete(InventoryPlace p) async {
    final state = context.read<AppState>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف القسم؟'),
        content: Text('سيُحذف «${p.name}». القسم الذي فيه أصناف لا يُحذف.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('إلغاء')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('حذف', style: TextStyle(color: Color(0xFFB3261E)))),
        ],
      ),
    );
    if (ok == true) await _run(() => state.removeInventoryPlace(p.id));
  }

  Widget _row(InventoryPlace p, List<InventoryPlace> siblings, int count, {bool header = false}) {
    final state = context.read<AppState>();
    final i = siblings.indexOf(p);
    void move(int to) {
      final ids = siblings.map((s) => s.id).toList()
        ..removeAt(i)
        ..insert(to, p.id);
      _run(() => state.reorderInventoryPlaces(ids));
    }

    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 14),
      child: Row(
        children: [
          Expanded(
            child: Text.rich(
              TextSpan(children: [
                TextSpan(text: p.name),
                TextSpan(text: '  ${ArabicFormat.number(count)}${p.hidden ? '  مخفي' : ''}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.normal, color: AppColors.textMuted)),
              ]),
              style: TextStyle(fontSize: header ? 14.5 : 13.5, fontWeight: header ? FontWeight.bold : FontWeight.w600, color: p.hidden ? AppColors.textMuted : (header ? AppColors.inventory : null)),
            ),
          ),
          IconButton(tooltip: 'لأعلى', icon: const Icon(Icons.arrow_upward, size: 18), onPressed: _busy || i == 0 ? null : () => move(i - 1)),
          IconButton(tooltip: 'لأسفل', icon: const Icon(Icons.arrow_downward, size: 18), onPressed: _busy || i == siblings.length - 1 ? null : () => move(i + 1)),
          PopupMenuButton<VoidCallback>(
            tooltip: 'خيارات القسم',
            enabled: !_busy,
            icon: const Icon(Icons.more_vert, size: 20),
            onSelected: (run) => run(),
            itemBuilder: (_) => [
              PopupMenuItem(value: () => _rename(p), child: const Text('تعديل الاسم')),
              if (!p.isMachine && p.parentId != null) PopupMenuItem(value: () => _changeGroup(p), child: const Text('نقل لمجموعة أخرى')),
              PopupMenuItem(value: () => _run(() => state.updateInventoryPlace(p.id, {'hidden': !p.hidden})), child: Text(p.hidden ? 'إظهار' : 'إخفاء')),
              PopupMenuItem(value: () => _delete(p), child: const Text('حذف', style: TextStyle(color: Color(0xFFB3261E)))),
            ],
          ),
        ],
      ),
    );
  }

  Widget _box(List<Widget> children) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.symmetric(vertical: 4),
        decoration: BoxDecoration(color: AppColors.surface, border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(16)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      );

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final canManage = canManageInventory(context.watch<AuthService>().currentUser?.role ?? AppRole.maintenanceTechnician);
    if (!canManage) {
      return const Scaffold(
        appBar: ScreenTopBar(title: 'أقسام المخزون'),
        body: Center(child: Text('تعديل الأقسام لمسؤول المخزون والإدارة فقط', style: TextStyle(color: AppColors.textMuted))),
      );
    }
    int typeCount(String id) => state.inventoryItems.where((i) => i.sectionId == id).length;
    int machineCount(String id) => state.inventoryItems.where((i) => i.machineId == id).length;
    final groups = state.inventoryGroups;
    final machines = state.inventoryMachines;
    const pad = EdgeInsets.fromLTRB(16, 14, 16, 24);

    return DefaultTabController(
      length: 2,
      initialIndex: widget.showMachines ? 1 : 0,
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          title: const Text('أقسام المخزون', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
          bottom: const TabBar(tabs: [Tab(text: 'الأنواع'), Tab(text: 'المكائن')]),
        ),
        body: TabBarView(
          children: [
            ListView(
              padding: pad,
              children: [
                for (final g in groups)
                  _box([
                    _row(g, groups, state.inventoryTypesOf(g.id).fold<int>(typeCount(g.id), (s, t) => s + typeCount(t.id)), header: true),
                    for (final t in state.inventoryTypesOf(g.id)) ...[
                      const Divider(height: 1, color: AppColors.divider),
                      _row(t, state.inventoryTypesOf(g.id), typeCount(t.id)),
                    ],
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton.icon(onPressed: _busy ? null : () => _add(isMachine: false, group: g), icon: const Icon(Icons.add, size: 18), label: const Text('نوع جديد')),
                    ),
                  ]),
                OutlinedButton.icon(onPressed: _busy ? null : () => _add(isMachine: false), icon: const Icon(Icons.add), label: const Text('مجموعة جديدة')),
              ],
            ),
            ListView(
              padding: pad,
              children: [
                if (machines.isNotEmpty)
                  _box([
                    for (final m in machines) ...[
                      if (m != machines.first) const Divider(height: 1, color: AppColors.divider),
                      _row(m, machines, machineCount(m.id)),
                    ],
                  ]),
                OutlinedButton.icon(onPressed: _busy ? null : () => _add(isMachine: true), icon: const Icon(Icons.add), label: const Text('مكينة جديدة')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
