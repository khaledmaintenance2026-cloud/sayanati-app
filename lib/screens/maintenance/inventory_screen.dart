import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../models/custody.dart';
import '../../models/inventory.dart';
import '../../models/maintenance_report.dart';
import '../../services/app_state.dart';
import '../../services/arabic_format.dart';
import '../../services/auth_service.dart';
import '../../services/constants.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../reference/reference_service.dart' show normalize, searchWords;
import 'inventory_places_screen.dart';
import 'inventory_quick_movement_sheet.dart';
import 'part_request_form_screen.dart';
import 'stock_issue_form_screen.dart';

/// قسم "المخزون والقطع" — تبويب مستقل بالتنقل السفلي (فُصل عن لوحة الصيانة
/// لاحقًا، راجع inventory_dashboard_screen.dart وmain.dart)، وليس تبويبًا
/// فرعيًا داخلها كما كان سابقًا. يبقى مقصورًا على فريق الصيانة والمخزون فقط
/// (فني/مسؤول صيانة، مسؤول المخزون، المصمم) — قرار صريح من الإدارة ألا يُفتح
/// لبقية الأقسام (إنتاج/سلامة) رغم استقلاليته. يحوي كتالوج أصناف
/// [InventoryItem] وطلبات قطع [PartRequest] — راجع routes/inventory.js
/// وschema.sql لدورة الحالة الكاملة قبل تعديل هذا الملف: الفني يطلب ←
/// (اختياريًا) مصمم يرفع تصميمًا ← مسؤول المخزون يؤكد الصرف (هنا فقط يُخصم
/// الرصيد) ← إرجاع اختياري لو لم تُستخدم.
///
/// هذا الودجت [InventorySection] نفسه بلا Scaffold خاص به (محتوى قابل
/// للتضمين) — يُستخدم مباشرة من [InventoryDashboardScreen] في
/// inventory_dashboard_screen.dart الذي يضيف AppBar/Scaffold حوله.
/// أقسام تبويب "المخزون" الثلاثة — كتالوج الأصناف الاستهلاكية، طلبات
/// القطع، والعهدة (عدة/معدات تُسلَّم وتُرجَع، راجع models/custody.dart).
enum _InvTab { items, requests, custody }

/// طريقة تصفح الأصناف: شجرة الأنواع، أو المكائن، أو القائمة الكاملة.
enum _Browse { types, machines, all }

/// قوائم سريعة غير مرتبطة بقسم.
enum _Quick { review, low, unsorted }

class InventorySection extends StatefulWidget {
  /// يفتح «حركة مخزون سريعة»، ويظهر كاختصار أعلى التصفح.
  final VoidCallback? onQuickMovement;
  const InventorySection({super.key, this.onQuickMovement});

  @override
  State<InventorySection> createState() => _InventorySectionState();
}

class _InventorySectionState extends State<InventorySection> {
  _InvTab _tab = _InvTab.items;
  _Browse _browse = _Browse.types;
  InventoryPlace? _place;
  _Quick? _quick;
  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode();
  final _selected = <String>{};

  @override
  void initState() {
    super.initState();
    _searchFocus.addListener(_refresh);
    Future.microtask(() {
      if (!mounted) return;
      final state = context.read<AppState>();
      state.reloadInventoryPlaces();
      state.reloadInventoryItems();
      state.reloadPartRequests();
      state.reloadCustodyItems();
    });
  }

  @override
  void dispose() {
    _searchFocus.removeListener(_refresh);
    _searchFocus.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  /// وقت البحث تختفي البطاقات والأزرار، فتأخذ النتائج كل المساحة فوق الكيبورد.
  bool get _searching => _tab == _InvTab.items && (_searchFocus.hasFocus || _searchCtrl.text.trim().isNotEmpty);
  bool get _insideList => _place != null || _quick != null;

  void _closeSearch() {
    _searchCtrl.clear();
    _searchFocus.unfocus();
    setState(() {});
  }

  void _backToBrowse() => setState(() {
        _place = null;
        _quick = null;
        _selected.clear();
      });

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final currentUser = context.watch<AuthService>().currentUser;
    final role = currentUser?.role ?? AppRole.maintenanceTechnician;
    final canManage = canManageInventory(role);
    // مسؤول المخزون (inventoryManager) مضاف هنا صراحة — قرار 2026-10-03 — كان
    // يملك صلاحية تقديم طلب قطعة على السيرفر بالفعل وغير قادر على الوصول لها
    // من الواجهة فقط. المصمم عمدًا غير مضاف هنا (لم يُطلب له هذا تحديدًا —
    // راجع نفس القيد على routes/inventory.js: POST /part-requests).
    final canRequestParts = role == AppRole.admin || isMaintenanceRole(role) || role == AppRole.inventoryManager;
    final canDesign = role == AppRole.admin || role == AppRole.maintenanceManager || isDesigner(role);

    final openRequests = state.partRequests.where((p) => p.status == PartRequestStatus.pendingDesign || p.status == PartRequestStatus.pendingIssue).length;
    final searching = _searching;
    final canPop = _tab != _InvTab.items || (!searching && !_insideList && _selected.isEmpty);

    return PopScope(
      canPop: canPop,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_selected.isNotEmpty) {
          setState(_selected.clear);
        } else if (searching) {
          _closeSearch();
        } else {
          _backToBrowse();
        }
      },
      child: Stack(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!searching) ...[
                Container(
                  key: const ValueKey('inv_tabs'),
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(color: AppColors.divider, borderRadius: BorderRadius.circular(12)),
                  child: Row(
                    children: [
                      Expanded(child: _InnerSegment(label: 'الأصناف', selected: _tab == _InvTab.items, onTap: () => setState(() => _tab = _InvTab.items))),
                      Expanded(
                        child: _InnerSegment(label: 'الطلبات', badge: openRequests, selected: _tab == _InvTab.requests, onTap: () => setState(() => _tab = _InvTab.requests)),
                      ),
                      Expanded(child: _InnerSegment(label: 'العهدة', selected: _tab == _InvTab.custody, onTap: () => setState(() => _tab = _InvTab.custody))),
                    ],
                  ),
                ),
                const SizedBox(key: ValueKey('inv_tabs_gap'), height: 10),
              ],
              if (_tab == _InvTab.items) _buildSearchField(),
              if (_tab == _InvTab.items) const SizedBox(key: ValueKey('inv_search_gap'), height: 10),
              Expanded(
                key: const ValueKey('inv_body'),
                child: _tab == _InvTab.items
                    ? _buildItemsBody(context, state, searching: searching, canManage: canManage, canRequestParts: canRequestParts)
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (_tab == _InvTab.requests && state.partRequestsError != null)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: InfoNote(text: state.partRequestsError!, color: const Color(0xFFB3261E), icon: Icons.error_outline),
                            ),
                          if (_tab == _InvTab.custody && state.custodyItemsError != null)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: InfoNote(text: state.custodyItemsError!, color: const Color(0xFFB3261E), icon: Icons.error_outline),
                            ),
                          if (_tab == _InvTab.requests && canManage && state.partRequests.where((p) => p.status == PartRequestStatus.pendingIssue).length > 1)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(foregroundColor: AppColors.inventory, minimumSize: const Size.fromHeight(46)),
                                onPressed: () => openStockIssueForm(context),
                                icon: const Icon(Icons.outbox_outlined, size: 18),
                                label: const Text('صرف عدة طلبات في سند واحد'),
                              ),
                            ),
                          Expanded(
                            child: _tab == _InvTab.requests
                                ? _buildRequestsList(context, state, canManage: canManage, canDesign: canDesign, currentUserId: currentUser?.uid)
                                : _buildCustodyList(context, state, canManage: canManage),
                          ),
                          const SizedBox(height: 64),
                        ],
                      ),
              ),
              if (_tab == _InvTab.items && _selected.isNotEmpty) _buildSelectionBar(context),
            ],
          ),
          if (!searching && _selected.isEmpty)
            Positioned(
              bottom: 4,
              left: 4,
              child: _tab == _InvTab.items
                  ? (canManage
                      ? FloatingActionButton.extended(
                          heroTag: 'inv_add_item',
                          backgroundColor: AppColors.inventory,
                          onPressed: () => _openItemForm(
                            context,
                            defaultSectionId: _place?.isMachine == false ? _place!.id : null,
                            defaultMachineId: _place?.isMachine == true ? _place!.id : null,
                          ),
                          icon: const Icon(Icons.add, color: Colors.white),
                          label: const Text('صنف جديد', style: TextStyle(color: Colors.white)),
                        )
                      : const SizedBox.shrink())
                  : (_tab == _InvTab.requests
                      ? (canRequestParts
                          ? FloatingActionButton.extended(
                              heroTag: 'inv_add_request',
                              backgroundColor: AppColors.inventory,
                              onPressed: () => openPartRequestSheet(context),
                              icon: const Icon(Icons.add, color: Colors.white),
                              label: const Text('طلب قطعة', style: TextStyle(color: Colors.white)),
                            )
                          : const SizedBox.shrink())
                      : (canManage
                          ? FloatingActionButton.extended(
                              heroTag: 'inv_add_custody',
                              backgroundColor: AppColors.inventory,
                              onPressed: () => _openCustodyItemForm(context),
                              icon: const Icon(Icons.add, color: Colors.white),
                              label: const Text('عدة جديدة', style: TextStyle(color: Colors.white)),
                            )
                          : const SizedBox.shrink())),
            ),
        ],
      ),
    );
  }

  Widget _buildSearchField() {
    return TextField(
      key: const ValueKey('inv_search'),
      controller: _searchCtrl,
      focusNode: _searchFocus,
      textInputAction: TextInputAction.search,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        hintText: 'ابحث بالاسم أو رقم القطعة أو المكينة',
        prefixIcon: const Icon(Icons.search, size: 20),
        suffixIcon: _searching ? IconButton(tooltip: 'إغلاق البحث', icon: const Icon(Icons.close, size: 20), onPressed: _closeSearch) : null,
        filled: true,
        fillColor: AppColors.surface,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: const BorderSide(color: AppColors.border)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: const BorderSide(color: AppColors.border)),
      ),
    );
  }

  Widget _buildItemsBody(BuildContext context, AppState state, {required bool searching, required bool canManage, required bool canRequestParts}) {
    if (!state.inventoryItemsLoaded && state.inventoryItemsError == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final byId = {for (final p in state.inventoryPlaces) p.id: p};
    Widget card(InventoryItem i) => _buildItemCard(context, i, machine: byId[i.machineId]?.name, canManage: canManage, canRequestParts: canRequestParts);

    if (searching) {
      final words = searchWords(_searchCtrl.text);
      final found = words.isEmpty
          ? state.inventoryItems
          : state.inventoryItems.where((i) {
              final group = byId[byId[i.sectionId]?.parentId]?.name;
              final text = normalize([i.searchText, byId[i.machineId]?.name, group].whereType<String>().join(' '));
              return words.every(text.contains);
            }).toList();
      return _list([
        Padding(
          padding: const EdgeInsets.only(bottom: 2),
          child: Text(
            found.isEmpty ? 'لا توجد قطعة بهذا الاسم. جرّب كلمة أقصر أو رقم القطعة' : 'النتائج: ${ArabicFormat.number(found.length)}',
            style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted),
          ),
        ),
      ], found, card);
    }

    if (_insideList) {
      final place = _place == null ? null : (byId[_place!.id] ?? _place!);
      final title = place?.name ?? switch (_quick!) { _Quick.review => 'تحتاج مراجعة', _Quick.low => 'كمية منخفضة', _Quick.unsorted => 'غير مصنّف' };
      final items = state.inventoryItems.where((i) {
        if (place != null) return (place.isMachine ? i.machineId : i.sectionId) == place.id;
        return switch (_quick!) { _Quick.review => i.reviewNote != null, _Quick.low => i.isLow, _Quick.unsorted => i.sectionId == null };
      }).toList();
      final top = <Widget>[
        Row(
          children: [
            IconButton(tooltip: 'رجوع', icon: const Icon(Icons.arrow_back), onPressed: _backToBrowse),
            Expanded(child: Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold))),
            Text('${ArabicFormat.number(items.length)} صنف', style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted)),
          ],
        ),
        if (items.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('لا توجد أصناف هنا بعد', textAlign: TextAlign.center, style: TextStyle(color: AppColors.textMuted))),
      ];
      // داخل المكينة: الأصناف مجمّعة حسب النوع بترتيب الأقسام نفسه.
      if (place != null && place.isMachine) {
        final order = {for (var n = 0; n < state.inventoryPlaces.length; n++) state.inventoryPlaces[n].id: n};
        items.sort((a, b) => (order[a.sectionId] ?? 9999).compareTo(order[b.sectionId] ?? 9999));
        final rows = <Object>[];
        String? last;
        for (final i in items) {
          final type = i.category ?? 'غير مصنّف';
          if (type != last) rows.add(type);
          last = type;
          rows.add(i);
        }
        return _list(top, rows, (r) => r is InventoryItem ? card(r) : Text(r as String, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: AppColors.inventory)));
      }
      return _list(top, items, card);
    }

    return _buildBrowse(context, state, card: card, canManage: canManage);
  }

  Widget _list<T>(List<Widget> top, List<T> rows, Widget Function(T) build) {
    return RefreshIndicator(
      onRefresh: () => context.read<AppState>().reloadInventoryItems(),
      child: ListView.separated(
        // مفتاح لكل قائمة: القسم الجديد يبدأ من أوله، والرجوع يعيد لنفس مكان التصفح.
        key: PageStorageKey('inv-${_searching ? 'q${_searchCtrl.text}' : '${_browse.name}-${_place?.id}-${_quick?.name}'}'),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.only(bottom: 76),
        itemCount: top.length + rows.length,
        separatorBuilder: (_, __) => const SizedBox(height: 10),
        itemBuilder: (_, i) => i < top.length ? top[i] : build(rows[i - top.length]),
      ),
    );
  }

  Widget _buildBrowse(BuildContext context, AppState state, {required Widget Function(InventoryItem) card, required bool canManage}) {
    final items = state.inventoryItems;
    final typeCount = <String, int>{};
    final machineCount = <String, int>{};
    for (final i in items) {
      if (i.sectionId != null) typeCount[i.sectionId!] = (typeCount[i.sectionId!] ?? 0) + 1;
      if (i.machineId != null) machineCount[i.machineId!] = (machineCount[i.machineId!] ?? 0) + 1;
    }
    final low = items.where((i) => i.isLow).length;
    final review = items.where((i) => i.reviewNote != null).length;
    final unsorted = items.where((i) => i.sectionId == null).length;
    // "المواد المستهلكة" — إجمالي كمية طلبات القطع المصروفة فعليًا. قرار صريح من
    // الإدارة: تبقى العهدة مرتبطة محاسبيًا بالصيانة رغم استقلال تبويبها.
    final consumed = state.partRequests.where((p) => p.status == PartRequestStatus.issued).fold<int>(0, (sum, p) => sum + p.quantity);
    final custodyOpen = state.custodyItems.where((c) => c.isAssigned).length;

    void open({InventoryPlace? place, _Quick? quick}) => setState(() {
          _place = place;
          _quick = quick;
        });

    final top = <Widget>[
      if (state.inventoryItemsError != null) InfoNote(text: state.inventoryItemsError!, color: const Color(0xFFB3261E), icon: Icons.error_outline),
      Row(
        children: [
          Expanded(
            child: Wrap(
              spacing: 8,
              children: [
                for (final b in _Browse.values)
                  ChoiceChip(
                    label: Text(switch (b) { _Browse.types => 'الأنواع', _Browse.machines => 'المكائن', _Browse.all => 'الكل' }, style: const TextStyle(fontSize: 12.5)),
                    selected: _browse == b,
                    showCheckmark: false,
                    selectedColor: AppColors.inventory.withOpacity(0.16),
                    labelStyle: TextStyle(color: _browse == b ? AppColors.inventory : AppColors.textSecondary, fontWeight: FontWeight.w600),
                    onSelected: (_) => setState(() => _browse = b),
                  ),
              ],
            ),
          ),
          if (canManage && _browse != _Browse.all)
            IconButton(
              tooltip: 'تعديل الأقسام',
              icon: const Icon(Icons.tune, color: AppColors.inventory),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => InventoryPlacesScreen(showMachines: _browse == _Browse.machines))),
            ),
        ],
      ),
      // اختصارات صغيرة في سطر، حتى تبدأ القطع من أعلى الشاشة (طلب المالك 2026-12-30).
      if (widget.onQuickMovement != null || (canManage && review > 0) || low > 0)
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            spacing: 8,
            children: [
              if (canManage) _ShortcutChip(icon: Icons.outbox_outlined, label: 'سند صرف', onTap: () => openStockIssueForm(context)),
              if (widget.onQuickMovement != null) _ShortcutChip(icon: Icons.bolt_outlined, label: 'حركة سريعة', onTap: widget.onQuickMovement!),
              if (canManage && review > 0)
                _ShortcutChip(icon: Icons.rate_review_outlined, label: 'للمراجعة ${ArabicFormat.number(review)}', color: AppColors.warningText, onTap: () => open(quick: _Quick.review)),
              if (low > 0) _ShortcutChip(icon: Icons.trending_down, label: 'منخفضة ${ArabicFormat.number(low)}', color: const Color(0xFFB3261E), onTap: () => open(quick: _Quick.low)),
            ],
          ),
        ),
    ];
    final totals = Row(
      children: [
        KpiCard(value: ArabicFormat.number(items.length), label: 'أصناف', valueColor: AppColors.inventory),
        const SizedBox(width: 10),
        KpiCard(value: ArabicFormat.number(consumed), label: 'قطع صرفتها الصيانة', valueColor: AppColors.inventory),
        const SizedBox(width: 10),
        KpiCard(value: ArabicFormat.number(custodyOpen), label: 'عهدة مع الفنيين', valueColor: AppColors.inventory),
      ],
    );

    if (_browse == _Browse.all) return _list(top, items, card);

    // غير المدير لا يرى الأقسام الفارغة، والقسم المخفي يظهر فقط لو فيه أصناف.
    bool visible(InventoryPlace p, int count) => count > 0 || (canManage && !p.hidden);
    final rows = <Widget>[];
    if (_browse == _Browse.machines) {
      final list = state.inventoryMachines.where((m) => visible(m, machineCount[m.id] ?? 0)).toList();
      if (list.isNotEmpty) {
        rows.add(_PlaceBox(children: [
          for (final m in list) _PlaceRow(name: m.name, count: machineCount[m.id] ?? 0, icon: Icons.precision_manufacturing_outlined, onTap: () => open(place: m)),
        ]));
      }
    } else {
      for (final g in state.inventoryGroups) {
        final direct = typeCount[g.id] ?? 0;
        final types = state.inventoryTypesOf(g.id).where((t) => visible(t, typeCount[t.id] ?? 0)).toList();
        if (types.isEmpty && !visible(g, direct)) continue;
        final total = types.fold<int>(direct, (s, t) => s + (typeCount[t.id] ?? 0));
        rows.add(_PlaceBox(
          title: g.name,
          count: total,
          children: [
            if (types.isEmpty) _PlaceRow(name: g.name, count: direct, icon: Icons.category_outlined, onTap: () => open(place: g)),
            for (final t in types) _PlaceRow(name: t.name, count: typeCount[t.id] ?? 0, onTap: () => open(place: t)),
          ],
        ));
      }
      if (unsorted > 0) rows.add(_PlaceRow(name: 'غير مصنّف', count: unsorted, icon: Icons.help_outline, boxed: true, onTap: () => open(quick: _Quick.unsorted)));
    }
    rows.add(totals);
    return _list(top, rows, (w) => w);
  }

  Widget _buildSelectionBar(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      color: AppColors.background,
      child: Row(
        children: [
          IconButton(tooltip: 'إلغاء التحديد', icon: const Icon(Icons.close), onPressed: () => setState(_selected.clear)),
          Expanded(child: Text('محدد: ${ArabicFormat.number(_selected.length)}', style: const TextStyle(fontWeight: FontWeight.bold))),
          PopupMenuButton<bool>(
            tooltip: 'نقل',
            onSelected: (toMachine) => _moveSelected(context, toMachine: toMachine),
            itemBuilder: (_) => const [
              PopupMenuItem(value: false, child: Text('نقل لنوع')),
              PopupMenuItem(value: true, child: Text('ربط بمكينة')),
            ],
            child: const Padding(padding: EdgeInsets.all(12), child: Text('نقل', style: TextStyle(fontWeight: FontWeight.w600, color: AppColors.inventory))),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: AppColors.inventory),
            onPressed: () async {
              await openStockIssueForm(context, items: _selected);
              if (mounted) setState(_selected.clear);
            },
            icon: const Icon(Icons.outbox_outlined, size: 18),
            label: const Text('صرف'),
          ),
        ],
      ),
    );
  }

  Future<void> _moveSelected(BuildContext context, {required bool toMachine}) async {
    final state = context.read<AppState>();
    final messenger = ScaffoldMessenger.of(context);
    final pick = await pickInventoryPlace(context, machines: toMachine, emptyLabel: toMachine ? 'بدون مكينة' : 'غير مصنّف', markCurrent: false);
    if (pick == null) return;
    try {
      final count = _selected.length;
      await state.moveInventoryItems(_selected.toList(), toMachine: toMachine, place: pick.place);
      if (!mounted) return;
      setState(_selected.clear);
      messenger.showSnackBar(SnackBar(content: Text('تم نقل ${ArabicFormat.number(count)} إلى: ${pick.place?.name ?? (toMachine ? 'بدون مكينة' : 'غير مصنّف')}')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('تعذّر النقل: $e')));
    }
  }

  Widget _buildItemCard(BuildContext context, InventoryItem item, {String? machine, required bool canManage, required bool canRequestParts}) {
    final selected = _selected.contains(item.id);
    void toggle() => setState(() => selected ? _selected.remove(item.id) : _selected.add(item.id));
    final photos = item.allPhotos;
    final sub = [
      if (item.nameEn != null) item.nameEn!,
      if (item.partNo != null) '#${item.partNo}',
      if (item.maker != null) item.maker!,
    ].join(' · ');
    final place = [item.category ?? 'غير مصنّف', if (machine != null) machine].join(' · ');
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onLongPress: canManage ? toggle : null,
      onTap: _selected.isNotEmpty ? toggle : (canManage ? () => _openItemForm(context, existing: item) : null),
      child: Container(
        padding: const EdgeInsetsDirectional.fromSTEB(12, 12, 4, 12),
        decoration: BoxDecoration(
          color: selected ? AppColors.inventory.withOpacity(0.08) : AppColors.surface,
          border: Border.all(color: selected ? AppColors.inventory : (item.isLow ? const Color(0xFFB3261E).withOpacity(0.4) : AppColors.border)),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            if (photos.isNotEmpty) ...[
              _InventoryItemThumb(urls: [for (final p in photos) '$kApiOrigin$p']),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_isolateCodes(item.name), style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold)),
                  if (sub.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(sub, style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                  ],
                  const SizedBox(height: 2),
                  Text(place, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      StatusPill(
                        label: '${ArabicFormat.number(item.quantity)} ${item.unit}',
                        color: item.isLow || item.quantity == 0 ? const Color(0xFFB3261E) : AppColors.inventory,
                        background: item.isLow || item.quantity == 0 ? const Color(0x14B3261E) : AppColors.inventory.withOpacity(0.1),
                      ),
                      if (canManage && item.reviewNote != null) StatusPill(label: 'راجع', color: AppColors.warningText, background: AppColors.warningText.withOpacity(0.1)),
                    ],
                  ),
                  if (canManage && item.reviewNote != null) ...[
                    const SizedBox(height: 4),
                    Text(item.reviewNote!, style: const TextStyle(fontSize: 11.5, color: AppColors.warningText)),
                  ],
                  if ((item.supplierName ?? '').isNotEmpty || (item.siteName ?? '').isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      [
                        if ((item.supplierName ?? '').isNotEmpty) 'المورّد: ${item.supplierName}',
                        if ((item.siteName ?? '').isNotEmpty) 'الموقع: ${item.siteName}',
                      ].join('  •  '),
                      style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted),
                    ),
                  ],
                ],
              ),
            ),
            if (canRequestParts && _selected.isEmpty)
              IconButton(
                tooltip: 'طلب هذه القطعة',
                icon: const Icon(Icons.add_shopping_cart_outlined, size: 20, color: AppColors.inventory),
                onPressed: () => openPartRequestSheet(context, preselected: item),
              ),
            if (canManage && _selected.isEmpty)
              PopupMenuButton<VoidCallback>(
                tooltip: 'خيارات الصنف',
                icon: const Icon(Icons.more_vert, size: 20, color: AppColors.textMuted),
                onSelected: (run) => run(),
                itemBuilder: (_) => [
                  PopupMenuItem(value: () => _openItemForm(context, existing: item), child: const Text('تعديل')),
                  PopupMenuItem(value: () => openQuickMovementSheet(context, preselected: item), child: const Text('توريد أو صرف أو جرد')),
                  PopupMenuItem(value: toggle, child: const Text('تحديد للصرف أو النقل')),
                  PopupMenuItem(value: () => _confirmDeleteItem(context, item), child: const Text('حذف', style: TextStyle(color: Color(0xFFB3261E)))),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildRequestsList(
    BuildContext context,
    AppState state, {
    required bool canManage,
    required bool canDesign,
    required String? currentUserId,
  }) {
    if (!state.partRequestsLoaded && state.partRequestsError == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (state.partRequests.isEmpty) {
      return const Center(child: Text('لا توجد طلبات قطع بعد', style: TextStyle(color: AppColors.textMuted)));
    }
    return RefreshIndicator(
      onRefresh: () => state.reloadPartRequests(),
      child: ListView.separated(
        itemCount: state.partRequests.length,
        separatorBuilder: (_, __) => const SizedBox(height: 10),
        itemBuilder: (context, i) => _PartRequestCard(
          request: state.partRequests[i],
          canManage: canManage,
          canDesign: canDesign,
          // إلغاء الطلب متاح لصاحبه فقط (لو لم يُصرف بعد) أو لمن يدير المخزون
          // — بنفس القيد الملزم فعليًا على السيرفر (راجع DELETE
          // /part-requests/:id في routes/inventory.js). زر يظهر ثم يُرفض
          // بـ٤٠٣ تجربة استخدام سيئة، فنخفيه هنا مسبقًا بدل ذلك.
          canCancel: canManage || (currentUserId != null && state.partRequests[i].requestedByUserId == currentUserId),
          onDesign: () => _openDesignSheet(context, state.partRequests[i]),
          onIssue: () => _confirmIssue(context, state.partRequests[i]),
          onReturn: () => _confirmReturn(context, state.partRequests[i]),
          onCancel: () => _confirmCancelRequest(context, state.partRequests[i]),
          onToPurchase: () => _confirmToPurchase(context, state.partRequests[i]),
        ),
      ),
    );
  }

  // -------------------------------------------------------------------
  // نماذج/حوارات
  // -------------------------------------------------------------------

  Future<void> _openItemForm(BuildContext context, {InventoryItem? existing, String? defaultSectionId, String? defaultMachineId}) async {
    final appState = context.read<AppState>();
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    String? sectionId = existing == null ? defaultSectionId : existing.sectionId;
    String? machineId = existing == null ? defaultMachineId : existing.machineId;
    bool reviewed = false;
    final removedExtras = <String>{};
    Uint8List? extraBytes;
    String? extraDataUrl;
    final unitCtrl = TextEditingController(text: existing?.unit ?? 'قطعة');
    final quantityCtrl = TextEditingController(text: (existing?.quantity ?? 0).toString());
    final minQuantityCtrl = TextEditingController(text: existing?.minQuantity?.toString() ?? '');
    final notesCtrl = TextEditingController(text: existing?.notes ?? '');
    final nameEnCtrl = TextEditingController(text: existing?.nameEn ?? '');
    final partNoCtrl = TextEditingController(text: existing?.partNo ?? '');
    final makerCtrl = TextEditingController(text: existing?.maker ?? '');
    String? supplierId = existing?.supplierId;
    String? siteId = existing?.siteId;
    bool submitting = false;
    String? error;
    // صورة الصنف: صورة جديدة مختارة (bytes + data URL) أو حذف الصورة الحالية.
    Uint8List? photoBytes;
    String? photoDataUrl;
    bool removePhoto = false;

    Future<void> pickItemPhoto(void Function(void Function()) setSheetState, ImageSource source, {bool extra = false}) async {
      try {
        final picked = await ImagePicker().pickImage(source: source, maxWidth: 1600, imageQuality: 85);
        if (picked == null) return;
        final bytes = await picked.readAsBytes();
        final lower = picked.name.toLowerCase();
        final ext = lower.endsWith('.png') ? 'png' : (lower.endsWith('.webp') ? 'webp' : 'jpeg');
        setSheetState(() {
          final url = 'data:image/$ext;base64,${base64Encode(bytes)}';
          if (extra) {
            extraBytes = bytes;
            extraDataUrl = url;
          } else {
            photoBytes = bytes;
            photoDataUrl = url;
            removePhoto = false;
          }
        });
      } catch (e) {
        setSheetState(() => error = 'تعذّر اختيار الصورة: $e');
      }
    }

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
          child: Container(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
            decoration: const BoxDecoration(color: AppColors.background, borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(existing == null ? 'إضافة صنف جديد' : 'تعديل الصنف', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 16),
                  const Align(alignment: Alignment.centerRight, child: Text('صورة الصنف (اختياري)', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                  const SizedBox(height: 6),
                  Builder(builder: (_) {
                    final hasOld = !removePhoto && photoBytes == null && existing?.imagePath != null && existing!.imagePath!.isNotEmpty;
                    final Widget preview = photoBytes != null
                        ? Image.memory(photoBytes!, fit: BoxFit.cover)
                        : hasOld
                            ? Image.network('$kApiOrigin${existing!.imagePath}', fit: BoxFit.cover, errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined, color: AppColors.textMuted))
                            : const Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(Icons.add_a_photo_outlined, color: AppColors.inventory, size: 30),
                                  SizedBox(height: 6),
                                  Text('أضف صورة', style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
                                ],
                              );
                    final hasPhoto = photoBytes != null || hasOld;
                    return Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Container(width: 96, height: 96, color: AppColors.surface, child: preview),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              OutlinedButton.icon(
                                icon: const Icon(Icons.photo_camera_outlined, size: 18),
                                label: const Text('التقاط بالكاميرا'),
                                onPressed: () => pickItemPhoto(setSheetState, ImageSource.camera),
                              ),
                              OutlinedButton.icon(
                                icon: const Icon(Icons.photo_library_outlined, size: 18),
                                label: const Text('من المعرض'),
                                onPressed: () => pickItemPhoto(setSheetState, ImageSource.gallery),
                              ),
                              if (hasPhoto)
                                TextButton.icon(
                                  icon: const Icon(Icons.delete_outline, size: 18, color: Color(0xFFB3261E)),
                                  label: const Text('حذف الصورة', style: TextStyle(color: Color(0xFFB3261E))),
                                  onPressed: () => setSheetState(() {
                                    photoBytes = null;
                                    photoDataUrl = null;
                                    removePhoto = existing?.imagePath != null;
                                  }),
                                ),
                            ],
                          ),
                        ),
                      ],
                    );
                  }),
                  if (existing != null) ...[
                    const SizedBox(height: 12),
                    const Align(alignment: Alignment.centerRight, child: Text('صور إضافية', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                    const SizedBox(height: 6),
                    SizedBox(
                      height: 72,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          for (final p in existing.extraPhotos.where((p) => !removedExtras.contains(p)))
                            _ExtraPhoto(
                              image: Image.network('$kApiOrigin$p', width: 72, height: 72, cacheWidth: 216, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined, color: AppColors.textMuted)),
                              onRemove: () => setSheetState(() => removedExtras.add(p)),
                            ),
                          if (extraBytes != null)
                            _ExtraPhoto(
                              image: Image.memory(extraBytes!, width: 72, height: 72, fit: BoxFit.cover),
                              onRemove: () => setSheetState(() {
                                extraBytes = null;
                                extraDataUrl = null;
                              }),
                            )
                          else
                            SizedBox(
                              width: 72,
                              child: OutlinedButton(
                                style: OutlinedButton.styleFrom(padding: EdgeInsets.zero),
                                onPressed: () => pickItemPhoto(setSheetState, ImageSource.gallery, extra: true),
                                child: const Icon(Icons.add_a_photo_outlined, color: AppColors.inventory, semanticLabel: 'إضافة صورة'),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  const Align(alignment: Alignment.centerRight, child: Text('اسم الصنف', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                  const SizedBox(height: 6),
                  TextField(controller: nameCtrl, decoration: _fieldDecoration(hint: 'مثال: سير ناقل ٥ سم'), onChanged: (_) => setSheetState(() {})),
                  const SizedBox(height: 12),
                  const Align(alignment: Alignment.centerRight, child: Text('الاسم بالإنجليزي (اختياري)', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                  const SizedBox(height: 6),
                  TextField(controller: nameEnCtrl, textDirection: TextDirection.ltr, decoration: _fieldDecoration(hint: 'e.g. Conveyor belt 5 cm')),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(child: TextField(controller: partNoCtrl, textDirection: TextDirection.ltr, decoration: _fieldDecoration(hint: 'رقم القطعة Part No.'))),
                      const SizedBox(width: 8),
                      Expanded(child: TextField(controller: makerCtrl, decoration: _fieldDecoration(hint: 'الشركة المصنعة'))),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _PlaceField(label: 'النوع', emptyLabel: 'غير مصنّف', isMachine: false, value: sectionId, fallback: existing?.category, onChanged: (v) => setSheetState(() => sectionId = v)),
                  const SizedBox(height: 12),
                  _PlaceField(label: 'المكينة (اختياري)', emptyLabel: 'بدون مكينة', isMachine: true, value: machineId, onChanged: (v) => setSheetState(() => machineId = v)),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('وحدة القياس', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                            const SizedBox(height: 6),
                            TextField(controller: unitCtrl, decoration: _fieldDecoration(hint: 'قطعة / متر / لتر')),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('الكمية الحالية', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                            const SizedBox(height: 6),
                            TextField(controller: quantityCtrl, keyboardType: TextInputType.number, decoration: _fieldDecoration(hint: '0')),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Align(
                    alignment: Alignment.centerRight,
                    child: Text('الحد الأدنى للتنبيه (اختياري)', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  ),
                  const SizedBox(height: 6),
                  TextField(controller: minQuantityCtrl, keyboardType: TextInputType.number, decoration: _fieldDecoration(hint: 'مثال: ٥')),
                  const SizedBox(height: 12),
                  const Align(alignment: Alignment.centerRight, child: Text('المورّد (اختياري)', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                  const SizedBox(height: 6),
                  DropdownButtonFormField<String?>(
                    value: supplierId,
                    decoration: _fieldDecoration(),
                    isExpanded: true,
                    items: [
                      const DropdownMenuItem<String?>(value: null, child: Text('بلا مورّد', style: TextStyle(color: AppColors.textMuted))),
                      ...appState.suppliers
                          .where((s) => s.active || s.id == supplierId)
                          .map((s) => DropdownMenuItem<String?>(value: s.id, child: Text(s.name, overflow: TextOverflow.ellipsis))),
                    ],
                    onChanged: (v) => setSheetState(() => supplierId = v),
                  ),
                  const SizedBox(height: 12),
                  const Align(alignment: Alignment.centerRight, child: Text('موقع العمل (اختياري)', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                  const SizedBox(height: 6),
                  DropdownButtonFormField<String?>(
                    value: siteId,
                    decoration: _fieldDecoration(),
                    isExpanded: true,
                    items: [
                      const DropdownMenuItem<String?>(value: null, child: Text('بلا موقع', style: TextStyle(color: AppColors.textMuted))),
                      ...appState.workSites
                          .where((s) => s.active || s.id == siteId)
                          .map((s) => DropdownMenuItem<String?>(value: s.id, child: Text(s.name, overflow: TextOverflow.ellipsis))),
                    ],
                    onChanged: (v) => setSheetState(() => siteId = v),
                  ),
                  const SizedBox(height: 12),
                  const Align(alignment: Alignment.centerRight, child: Text('ملاحظات (اختياري)', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                  const SizedBox(height: 6),
                  TextField(controller: notesCtrl, minLines: 2, maxLines: 3, decoration: _fieldDecoration()),
                  if (existing?.reviewNote != null) ...[
                    const SizedBox(height: 12),
                    InfoNote(text: existing!.reviewNote!, color: AppColors.warningText, icon: Icons.rate_review_outlined),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: reviewed,
                      onChanged: (v) => setSheetState(() => reviewed = v ?? false),
                      title: const Text('راجعته وبياناته صحيحة', style: TextStyle(fontSize: 13.5)),
                    ),
                  ],
                  if (error != null) ...[
                    const SizedBox(height: 10),
                    InfoNote(text: error!, color: const Color(0xFFB3261E), icon: Icons.error_outline),
                  ],
                  const SizedBox(height: 18),
                  submitting
                      ? const Center(child: Padding(padding: EdgeInsets.all(8), child: CircularProgressIndicator(color: AppColors.inventory)))
                      : PrimaryButton(
                          label: existing == null ? 'إضافة الصنف' : 'حفظ التعديلات',
                          color: AppColors.inventory,
                          onPressed: nameCtrl.text.trim().isEmpty
                              ? null
                              : () async {
                                  final name = nameCtrl.text.trim();
                                  if (name.isEmpty) return;
                                  setSheetState(() {
                                    submitting = true;
                                    error = null;
                                  });
                                  try {
                                    final qty = int.tryParse(quantityCtrl.text.trim()) ?? 0;
                                    final minQty = minQuantityCtrl.text.trim().isEmpty ? null : int.tryParse(minQuantityCtrl.text.trim());
                                    final category = existing?.category;
                                    final extra = <String, dynamic>{
                                      // لو لم تُحمَّل الأقسام (انقطاع) لا نرسلها، فيبقى مكان الصنف كما هو.
                                      if (appState.inventoryPlacesLoaded) 'sectionId': sectionId,
                                      if (appState.inventoryPlacesLoaded) 'machineId': machineId,
                                      if (reviewed) 'reviewNote': null,
                                      if (removedExtras.isNotEmpty) 'removePhotos': removedExtras.toList(),
                                      if (extraDataUrl != null) 'addPhoto': extraDataUrl,
                                    };
                                    final unit = unitCtrl.text.trim().isEmpty ? 'قطعة' : unitCtrl.text.trim();
                                    final notes = notesCtrl.text.trim().isEmpty ? null : notesCtrl.text.trim();
                                    if (existing == null) {
                                      await appState.addInventoryItem(
                                        name: name,
                                        category: category,
                                        unit: unit,
                                        quantity: qty,
                                        minQuantity: minQty,
                                        notes: notes,
                                        supplierId: supplierId,
                                        siteId: siteId,
                                        imageDataUrl: photoDataUrl,
                                        nameEn: nameEnCtrl.text.trim(),
                                        partNo: partNoCtrl.text.trim(),
                                        maker: makerCtrl.text.trim(),
                                        extra: extra,
                                      );
                                    } else {
                                      await appState.updateInventoryItem(
                                        existing.id,
                                        name: name,
                                        category: category,
                                        unit: unit,
                                        quantity: qty,
                                        minQuantity: minQty,
                                        notes: notes,
                                        supplierId: supplierId,
                                        siteId: siteId,
                                        imageDataUrl: photoDataUrl,
                                        nameEn: nameEnCtrl.text.trim(),
                                        partNo: partNoCtrl.text.trim(),
                                        maker: makerCtrl.text.trim(),
                                        extra: extra,
                                        removeImage: removePhoto,
                                      );
                                    }
                                    if (ctx.mounted) Navigator.of(ctx).pop();
                                  } catch (e) {
                                    setSheetState(() {
                                      submitting = false;
                                      error = 'تعذّر الحفظ: $e';
                                    });
                                  }
                                },
                        ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _confirmDeleteItem(BuildContext context, InventoryItem item) async {
    final appState = context.read<AppState>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف الصنف؟'),
        content: Text('سيُحذف "${item.name}" نهائيًا من الكتالوج.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('إلغاء')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('حذف', style: TextStyle(color: Color(0xFFB3261E)))),
        ],
      ),
    );
    if (ok == true) await appState.removeInventoryItem(item.id);
  }

  Future<void> _openDesignSheet(BuildContext context, PartRequest request) async {
    final appState = context.read<AppState>();
    Uint8List? photoBytes;
    String? photoDataUrl;
    final notesCtrl = TextEditingController();
    bool submitting = false;
    String? error;

    Future<void> pickPhoto(BuildContext ctx, void Function(void Function()) setSheetState, ImageSource source) async {
      try {
        final picked = await ImagePicker().pickImage(source: source, maxWidth: 2000, imageQuality: 90);
        if (picked == null) return;
        final bytes = await picked.readAsBytes();
        final name = picked.name.toLowerCase();
        final ext = name.endsWith('.png') ? 'png' : (name.endsWith('.webp') ? 'webp' : 'jpeg');
        setSheetState(() {
          photoBytes = bytes;
          photoDataUrl = 'data:image/$ext;base64,${base64Encode(bytes)}';
        });
      } catch (e) {
        setSheetState(() => error = 'تعذّر اختيار الملف: $e');
      }
    }

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
          child: Container(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
            decoration: const BoxDecoration(color: AppColors.background, borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('رفع تصميم — ${request.itemName}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 16),
                  InkWell(
                    onTap: () => showModalBottomSheet(
                      context: ctx,
                      builder: (sheetCtx) => SafeArea(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ListTile(
                              leading: const Icon(Icons.photo_camera_outlined),
                              title: const Text('التقاط صورة بالكاميرا'),
                              onTap: () {
                                Navigator.of(sheetCtx).pop();
                                pickPhoto(ctx, setSheetState, ImageSource.camera);
                              },
                            ),
                            ListTile(
                              leading: const Icon(Icons.photo_library_outlined),
                              title: const Text('اختيار من المعرض'),
                              onTap: () {
                                Navigator.of(sheetCtx).pop();
                                pickPhoto(ctx, setSheetState, ImageSource.gallery);
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                    borderRadius: BorderRadius.circular(14),
                    child: Container(
                      height: 140,
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        border: Border.all(color: AppColors.border),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: photoBytes == null
                          ? const Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.add_a_photo_outlined, size: 26, color: AppColors.textMuted),
                                  SizedBox(height: 6),
                                  Text('إرفاق ملف/صورة التصميم', style: TextStyle(fontSize: 12.5, color: AppColors.textMuted)),
                                ],
                              ),
                            )
                          : ClipRRect(
                              borderRadius: BorderRadius.circular(14),
                              child: Image.memory(photoBytes!, fit: BoxFit.cover, width: double.infinity),
                            ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Align(alignment: Alignment.centerRight, child: Text('ملاحظات التصميم (اختياري)', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                  const SizedBox(height: 6),
                  TextField(controller: notesCtrl, minLines: 2, maxLines: 3, decoration: _fieldDecoration()),
                  if (error != null) ...[
                    const SizedBox(height: 10),
                    InfoNote(text: error!, color: const Color(0xFFB3261E), icon: Icons.error_outline),
                  ],
                  const SizedBox(height: 18),
                  submitting
                      ? const Center(child: Padding(padding: EdgeInsets.all(8), child: CircularProgressIndicator(color: AppColors.inventory)))
                      : PrimaryButton(
                          label: 'رفع التصميم وإنهاء المهمة',
                          color: AppColors.inventory,
                          icon: Icons.upload_outlined,
                          onPressed: photoDataUrl == null
                              ? null
                              : () async {
                                  setSheetState(() {
                                    submitting = true;
                                    error = null;
                                  });
                                  try {
                                    await appState.submitPartDesign(
                                      request.id,
                                      designFileDataUrl: photoDataUrl!,
                                      designNotes: notesCtrl.text.trim().isEmpty ? null : notesCtrl.text.trim(),
                                    );
                                    if (ctx.mounted) Navigator.of(ctx).pop();
                                  } catch (e) {
                                    setSheetState(() {
                                      submitting = false;
                                      error = 'تعذّر رفع التصميم: $e';
                                    });
                                  }
                                },
                        ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _confirmIssue(BuildContext context, PartRequest request) async {
    final appState = context.read<AppState>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تأكيد صرف القطعة؟'),
        content: Text('سيُخصم "${request.itemName}" (الكمية: ${request.quantity}) من رصيد المخزون فورًا.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('إلغاء')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('تأكيد الصرف')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await appState.issuePartRequest(request.id);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّر تأكيد الصرف: $e')));
      }
    }
  }

  Future<void> _confirmReturn(BuildContext context, PartRequest request) async {
    final appState = context.read<AppState>();
    final notesCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('إرجاع القطعة للمخزون؟'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('سيُعاد "${request.itemName}" (الكمية: ${request.quantity}) لرصيد المخزون — أُنجزت المهمة بدون استخدامها.'),
            const SizedBox(height: 10),
            TextField(controller: notesCtrl, decoration: const InputDecoration(hintText: 'سبب الإرجاع (اختياري)')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('إلغاء')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('تأكيد الإرجاع')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await appState.returnPartRequest(request.id, returnNotes: notesCtrl.text.trim().isEmpty ? null : notesCtrl.text.trim());
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّر إرجاع القطعة: $e')));
      }
    }
  }

  /// القطعة غير متوفرة بالمخزون: أمين المخزون يحوّل الطلب لطلب مشتريات يمر
  /// على اعتماد المشتريات ثم لوحة المشتريات (طلب خالد 2026-12-17).
  Future<void> _confirmToPurchase(BuildContext context, PartRequest request) async {
    final appState = context.read<AppState>();
    final noteCtrl = TextEditingController();
    bool urgent = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('القطعة غير متوفرة؟'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('سيُنشأ طلب مشتريات لـ"${request.itemName}" (الكمية: ${ArabicFormat.number(request.quantity)}) ويمر على اعتماد المشتريات. يصل الجروب وصاحب الطلب إشعار.'),
              const SizedBox(height: 10),
              TextField(controller: noteCtrl, maxLines: 2, decoration: const InputDecoration(hintText: 'ملاحظة للمشتريات (اختياري)')),
              CheckboxListTile(
                value: urgent,
                onChanged: (v) => setD(() => urgent = v ?? false),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('عاجل', style: TextStyle(fontSize: 13)),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('تراجع')),
            TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('تحويل للمشتريات')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      final purchaseId = await appState.sendPartRequestToPurchase(
        request.id,
        note: noteCtrl.text.trim().isEmpty ? null : noteCtrl.text.trim(),
        urgent: urgent,
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تم التحويل لطلب مشتريات #$purchaseId')));
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّر التحويل للمشتريات: $e')));
      }
    }
  }

  Future<void> _confirmCancelRequest(BuildContext context, PartRequest request) async {
    final appState = context.read<AppState>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('إلغاء الطلب؟'),
        content: Text('سيُلغى طلب "${request.itemName}" نهائيًا.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('تراجع')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('إلغاء الطلب', style: TextStyle(color: Color(0xFFB3261E)))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await appState.cancelPartRequest(request.id);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّر إلغاء الطلب: $e')));
      }
    }
  }

  // --------------------------------------------------------------------
  // "العهدة" — عدة ومعدات تُسلَّم لفني وتُرجَع لاحقًا (راجع models/custody.dart
  // وroutes/custody.js). قرار صريح من الإدارة: العهدة تبقى محاسبيًا جزءًا
  // من الصيانة رغم استقلال تبويب "المخزون" ككل — لذلك التسليم/الاسترجاع
  // مقصوران على من يدير المخزون (canManage) تمامًا كصرف/إرجاع طلب قطعة.
  // --------------------------------------------------------------------

  Widget _buildCustodyList(BuildContext context, AppState state, {required bool canManage}) {
    if (!state.custodyItemsLoaded && state.custodyItemsError == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (state.custodyItems.isEmpty) {
      return Center(
        child: Text(
          canManage ? 'لا توجد عهدة مسجّلة بعد — اضغط "عدة جديدة" للإضافة' : 'لا توجد عهدة مسجّلة بعد',
          style: const TextStyle(color: AppColors.textMuted),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: () => state.reloadCustodyItems(),
      child: ListView.separated(
        itemCount: state.custodyItems.length,
        separatorBuilder: (_, __) => const SizedBox(height: 10),
        itemBuilder: (context, i) {
          final item = state.custodyItems[i];
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: AppColors.surface,
              border: Border.all(color: item.isOverdue ? const Color(0xFFB3261E).withOpacity(0.4) : AppColors.border),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(child: Text(item.name, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold))),
                              if (item.isAssigned)
                                StatusPill(
                                  label: item.isOverdue ? 'متأخرة' : 'بعهدة فني',
                                  color: item.isOverdue ? const Color(0xFFB3261E) : AppColors.inventory,
                                  background: item.isOverdue ? const Color(0x14B3261E) : AppColors.inventory.withOpacity(0.12),
                                )
                              else
                                const StatusPill(label: 'متاحة', color: AppColors.successText, background: Color(0x1400A76F)),
                            ],
                          ),
                          if ((item.category != null && item.category!.isNotEmpty) || (item.code != null && item.code!.isNotEmpty)) ...[
                            const SizedBox(height: 4),
                            Text(
                              [
                                if (item.category != null && item.category!.isNotEmpty) item.category!,
                                if (item.code != null && item.code!.isNotEmpty) 'كود: ${item.code}',
                              ].join(' — '),
                              style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                            ),
                          ],
                          if (item.isAssigned) ...[
                            const SizedBox(height: 6),
                            Text(
                              'بحوزة: ${item.currentHolder ?? '—'}'
                              '${item.currentExpectedReturnAt != null ? ' — الإرجاع المتوقع: ${ArabicFormat.date(item.currentExpectedReturnAt!)}' : ''}',
                              style: TextStyle(
                                fontSize: 12,
                                color: item.isOverdue ? const Color(0xFFB3261E) : AppColors.textMuted,
                                fontWeight: item.isOverdue ? FontWeight.w600 : FontWeight.normal,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (canManage) ...[
                      IconButton(
                        icon: const Icon(Icons.edit_outlined, size: 19, color: AppColors.textMuted),
                        onPressed: () => _openCustodyItemForm(context, existing: item),
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete_outline, size: 19, color: Color(0xFFB3261E)),
                        onPressed: () => _confirmDeleteCustodyItem(context, item),
                      ),
                    ],
                  ],
                ),
                if (canManage) ...[
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: item.isAssigned
                        ? OutlinedButton.icon(
                            onPressed: () => _confirmReturnCustody(context, item),
                            icon: const Icon(Icons.assignment_return_outlined, size: 17),
                            label: const Text('استرجاع'),
                            style: OutlinedButton.styleFrom(foregroundColor: AppColors.inventory, side: const BorderSide(color: AppColors.inventory)),
                          )
                        : ElevatedButton.icon(
                            onPressed: () => _openAssignCustodySheet(context, item),
                            icon: const Icon(Icons.outbound_outlined, size: 17),
                            label: const Text('تسليم لفني'),
                            style: ElevatedButton.styleFrom(backgroundColor: AppColors.inventory, foregroundColor: Colors.white, elevation: 0),
                          ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _openCustodyItemForm(BuildContext context, {CustodyItem? existing}) async {
    final appState = context.read<AppState>();
    final categories = appState.previousCustodyCategories;
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final categoryCtrl = TextEditingController(text: existing?.category ?? '');
    final codeCtrl = TextEditingController(text: existing?.code ?? '');
    final notesCtrl = TextEditingController(text: existing?.notes ?? '');
    bool submitting = false;
    String? error;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
          child: Container(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
            decoration: const BoxDecoration(color: AppColors.background, borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(existing == null ? 'عدة جديدة' : 'تعديل العدة', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 16),
                  const Align(alignment: Alignment.centerRight, child: Text('الاسم', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                  const SizedBox(height: 6),
                  TextField(controller: nameCtrl, decoration: _fieldDecoration(hint: 'مثال: دريل كهربائي'), onChanged: (_) => setSheetState(() {})),
                  const SizedBox(height: 12),
                  const Align(alignment: Alignment.centerRight, child: Text('الفئة (اختياري)', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                  const SizedBox(height: 6),
                  TextField(controller: categoryCtrl, decoration: _fieldDecoration(hint: 'مثال: عدة كهربائية')),
                  if (categories.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: categories
                          .map((c) => ActionChip(
                                label: Text(c, style: const TextStyle(fontSize: 11.5)),
                                onPressed: () => setSheetState(() => categoryCtrl.text = c),
                              ))
                          .toList(),
                    ),
                  ],
                  const SizedBox(height: 12),
                  const Align(alignment: Alignment.centerRight, child: Text('كود/رقم العهدة (اختياري)', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                  const SizedBox(height: 6),
                  TextField(controller: codeCtrl, decoration: _fieldDecoration(hint: 'مثال: TOOL-014')),
                  const SizedBox(height: 12),
                  const Align(alignment: Alignment.centerRight, child: Text('ملاحظات (اختياري)', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                  const SizedBox(height: 6),
                  TextField(controller: notesCtrl, minLines: 2, maxLines: 3, decoration: _fieldDecoration()),
                  if (error != null) ...[
                    const SizedBox(height: 10),
                    InfoNote(text: error!, color: const Color(0xFFB3261E), icon: Icons.error_outline),
                  ],
                  const SizedBox(height: 18),
                  submitting
                      ? const Center(child: Padding(padding: EdgeInsets.all(8), child: CircularProgressIndicator(color: AppColors.inventory)))
                      : PrimaryButton(
                          label: existing == null ? 'إضافة' : 'حفظ التعديلات',
                          color: AppColors.inventory,
                          icon: existing == null ? Icons.add : Icons.check,
                          onPressed: nameCtrl.text.trim().isEmpty
                              ? null
                              : () async {
                                  setSheetState(() {
                                    submitting = true;
                                    error = null;
                                  });
                                  try {
                                    if (existing == null) {
                                      await appState.addCustodyItem(
                                        name: nameCtrl.text.trim(),
                                        category: categoryCtrl.text.trim().isEmpty ? null : categoryCtrl.text.trim(),
                                        code: codeCtrl.text.trim().isEmpty ? null : codeCtrl.text.trim(),
                                        notes: notesCtrl.text.trim().isEmpty ? null : notesCtrl.text.trim(),
                                      );
                                    } else {
                                      await appState.updateCustodyItem(
                                        existing.id,
                                        name: nameCtrl.text.trim(),
                                        category: categoryCtrl.text.trim().isEmpty ? null : categoryCtrl.text.trim(),
                                        code: codeCtrl.text.trim().isEmpty ? null : codeCtrl.text.trim(),
                                        notes: notesCtrl.text.trim().isEmpty ? null : notesCtrl.text.trim(),
                                      );
                                    }
                                    if (ctx.mounted) Navigator.of(ctx).pop();
                                  } catch (e) {
                                    setSheetState(() {
                                      submitting = false;
                                      error = 'تعذّر الحفظ: $e';
                                    });
                                  }
                                },
                        ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _confirmDeleteCustodyItem(BuildContext context, CustodyItem item) async {
    final appState = context.read<AppState>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف العدة؟'),
        content: Text('سيُحذف "${item.name}" نهائيًا من سجل العهدة.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('إلغاء')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('حذف', style: TextStyle(color: Color(0xFFB3261E)))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await appState.removeCustodyItem(item.id);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّر الحذف: $e')));
      }
    }
  }

  Future<void> _openAssignCustodySheet(BuildContext context, CustodyItem item) async {
    final appState = context.read<AppState>();
    final technicians = appState.technicians;
    final openWorkOrders = appState.maintenanceReports.where((r) => r.status != MaintenanceStatus.completed).toList();

    String? selectedTechnicianId;
    final customNameCtrl = TextEditingController();
    String? selectedWorkOrderId;
    DateTime? expectedReturnAt;
    final notesCtrl = TextEditingController();
    bool submitting = false;
    String? error;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
          child: Container(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
            decoration: const BoxDecoration(color: AppColors.background, borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('تسليم "${item.name}"', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 16),
                  const Align(alignment: Alignment.centerRight, child: Text('الفني المستلم', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                  const SizedBox(height: 6),
                  DropdownButtonFormField<String?>(
                    value: selectedTechnicianId,
                    decoration: _fieldDecoration(),
                    isExpanded: true,
                    items: [
                      const DropdownMenuItem<String?>(value: null, child: Text('فني غير مسجّل بالقائمة (اكتب اسمه أدناه)')),
                      ...technicians.map((t) => DropdownMenuItem<String?>(value: t.id, child: Text(t.name))),
                    ],
                    onChanged: (v) => setSheetState(() => selectedTechnicianId = v),
                  ),
                  if (selectedTechnicianId == null) ...[
                    const SizedBox(height: 12),
                    const Align(alignment: Alignment.centerRight, child: Text('اسم الفني', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                    const SizedBox(height: 6),
                    TextField(controller: customNameCtrl, decoration: _fieldDecoration(hint: 'اكتب اسم الفني المستلم'), onChanged: (_) => setSheetState(() {})),
                  ],
                  if (openWorkOrders.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    const Align(alignment: Alignment.centerRight, child: Text('ربط بأمر عمل مفتوح (اختياري)', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                    const SizedBox(height: 6),
                    DropdownButtonFormField<String?>(
                      value: selectedWorkOrderId,
                      decoration: _fieldDecoration(),
                      isExpanded: true,
                      items: [
                        const DropdownMenuItem<String?>(value: null, child: Text('بدون ربط')),
                        ...openWorkOrders.map((r) => DropdownMenuItem<String?>(value: r.id, child: Text('${r.equipment} — ${r.description}', overflow: TextOverflow.ellipsis))),
                      ],
                      onChanged: (v) => setSheetState(() => selectedWorkOrderId = v),
                    ),
                  ],
                  const SizedBox(height: 12),
                  const Align(alignment: Alignment.centerRight, child: Text('موعد الإرجاع المتوقع (اختياري)', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                  const SizedBox(height: 6),
                  InkWell(
                    borderRadius: BorderRadius.circular(13),
                    onTap: () async {
                      final picked = await showDatePicker(
                        context: ctx,
                        initialDate: expectedReturnAt ?? DateTime.now().add(const Duration(days: 1)),
                        firstDate: DateTime.now().subtract(const Duration(days: 1)),
                        lastDate: DateTime.now().add(const Duration(days: 365)),
                      );
                      if (picked != null) setSheetState(() => expectedReturnAt = picked);
                    },
                    child: InputDecorator(
                      decoration: _fieldDecoration(),
                      child: Row(
                        children: [
                          Expanded(child: Text(expectedReturnAt != null ? ArabicFormat.date(expectedReturnAt!) : 'بدون موعد محدد')),
                          if (expectedReturnAt != null)
                            IconButton(
                              icon: const Icon(Icons.close, size: 16),
                              onPressed: () => setSheetState(() => expectedReturnAt = null),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Align(alignment: Alignment.centerRight, child: Text('ملاحظات (اختياري)', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                  const SizedBox(height: 6),
                  TextField(controller: notesCtrl, minLines: 2, maxLines: 3, decoration: _fieldDecoration()),
                  if (error != null) ...[
                    const SizedBox(height: 10),
                    InfoNote(text: error!, color: const Color(0xFFB3261E), icon: Icons.error_outline),
                  ],
                  const SizedBox(height: 18),
                  submitting
                      ? const Center(child: Padding(padding: EdgeInsets.all(8), child: CircularProgressIndicator(color: AppColors.inventory)))
                      : PrimaryButton(
                          label: 'تسليم',
                          color: AppColors.inventory,
                          icon: Icons.outbound_outlined,
                          onPressed: (selectedTechnicianId == null && customNameCtrl.text.trim().isEmpty)
                              ? null
                              : () async {
                                  setSheetState(() {
                                    submitting = true;
                                    error = null;
                                  });
                                  try {
                                    await appState.assignCustodyItem(
                                      itemId: item.id,
                                      technicianId: selectedTechnicianId,
                                      assignedToName: selectedTechnicianId == null ? customNameCtrl.text.trim() : null,
                                      workOrderId: selectedWorkOrderId,
                                      expectedReturnAt: expectedReturnAt,
                                      notes: notesCtrl.text.trim().isEmpty ? null : notesCtrl.text.trim(),
                                    );
                                    if (ctx.mounted) Navigator.of(ctx).pop();
                                  } catch (e) {
                                    setSheetState(() {
                                      submitting = false;
                                      error = 'تعذّر تسليم العهدة: $e';
                                    });
                                  }
                                },
                        ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _confirmReturnCustody(BuildContext context, CustodyItem item) async {
    final appState = context.read<AppState>();
    final notesCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('استرجاع "${item.name}"؟'),
        content: TextField(
          controller: notesCtrl,
          minLines: 2,
          maxLines: 3,
          decoration: const InputDecoration(hintText: 'ملاحظات الاسترجاع (اختياري)', border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('تراجع')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('استرجاع')),
        ],
      ),
    );
    if (ok != true) return;
    if (item.currentAssignmentId == null) return;
    try {
      await appState.returnCustodyItem(item.currentAssignmentId!, returnNotes: notesCtrl.text.trim().isEmpty ? null : notesCtrl.text.trim());
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّر الاسترجاع: $e')));
      }
    }
  }
}

/// يفتح نموذج "طلب قطعة جديد" — دالة عامة على مستوى الملف (وليست تابعة
/// لحالة [InventorySection]) حتى تُستدعى من أي مكان في التطبيق لديه سياق
/// (BuildContext) يملك Provider لـ[AppState]، وهذا متوفر عمليًا في كل
/// شاشة (المزوّد على مستوى التطبيق في main.dart) — تحديدًا تستدعيها الآن
/// أيضًا شاشة إنجاز البلاغ (maintenance_task_close_screen.dart) عبر زر
/// "طلب قطعة لهذا البلاغ" مع تمرير [preselectedWorkOrder]، بلا حاجة
/// للانتقال لتبويب "المخزون" المستقل أولًا — الفني يطلب القطعة من داخل
/// شاشة البلاغ مباشرة والطلب يصل مربوطًا بنفس البلاغ تلقائيًا.
/// طلب المالك 2026-12-10: زر «طلب قطعة» في كل مكان يفتح صفحة «طلب قطع غيار» في
/// مرجع الصيانة (الخط ← الماكينة ← قطعها من الكتالوج ← رسالة واتساب، ويصل الطلب
/// لمستودع صيانتي من هناك) بدل النموذج القديم. النموذج القديم باقٍ كما هو باسم
/// [openPartRequestSheetInApp] لو احتجنا الرجوع إليه.
const String kReferencePartsRequestUrl = 'https://ref.almas2.com/#/orders';

///
/// طلب خالد 2026-12-17: الزر صار يفتح استمارة طلب قطعة داخل التطبيق
/// ([PartRequestFormScreen]) مربوطة بالبلاغ، تصل لجروب الصيانة ولأمين المخزون،
/// وكتالوج المرجع صار رابطًا داخل الاستمارة فقط.
Future<void> openPartRequestSheet(
  BuildContext context, {
  InventoryItem? preselected,
  MaintenanceReport? preselectedWorkOrder,
}) async {
  final sent = await Navigator.of(context).push<bool>(
    MaterialPageRoute(
      builder: (_) => PartRequestFormScreen(
        preselected: preselected,
        workOrder: preselectedWorkOrder,
        catalogUrl: kReferencePartsRequestUrl,
      ),
    ),
  );
  if (sent == true && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('تم إرسال طلب القطعة لجروب الصيانة وأمين المخزون')),
    );
  }
}

/// النموذج القديم لطلب قطعة داخل التطبيق (غير مستعمل حاليًا — راجع [openPartRequestSheet]).
Future<void> openPartRequestSheetInApp(
  BuildContext context, {
  InventoryItem? preselected,
  MaintenanceReport? preselectedWorkOrder,
}) async {
  final appState = context.read<AppState>();
  final items = appState.inventoryItems;
  final openWorkOrders = [
    ...appState.maintenanceReports.where((r) => r.status != MaintenanceStatus.completed),
  ];
  if (preselectedWorkOrder != null && !openWorkOrders.any((r) => r.id == preselectedWorkOrder.id)) {
    openWorkOrders.insert(0, preselectedWorkOrder);
  }

  String? selectedItemId = preselected?.id;
  final customNameCtrl = TextEditingController();
  final quantityCtrl = TextEditingController(text: '1');
  final notesCtrl = TextEditingController();
  String? selectedWorkOrderId = preselectedWorkOrder?.id;
  bool needsDesign = false;
  bool submitting = false;
  String? error;

  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheetState) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: Container(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
          decoration: const BoxDecoration(color: AppColors.background, borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('طلب قطعة جديد', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                const SizedBox(height: 16),
                const Align(alignment: Alignment.centerRight, child: Text('الصنف من الكتالوج', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                const SizedBox(height: 6),
                DropdownButtonFormField<String?>(
                  value: selectedItemId,
                  decoration: _fieldDecoration(),
                  isExpanded: true,
                  items: [
                    const DropdownMenuItem<String?>(value: null, child: Text('قطعة غير موجودة بالكتالوج (اكتب اسمها أدناه)')),
                    ...items.map((i) => DropdownMenuItem<String?>(value: i.id, child: Text('${i.name} — متوفر: ${i.quantity} ${i.unit}'))),
                  ],
                  onChanged: (v) => setSheetState(() => selectedItemId = v),
                ),
                if (selectedItemId == null) ...[
                  const SizedBox(height: 12),
                  const Align(alignment: Alignment.centerRight, child: Text('اسم القطعة', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                  const SizedBox(height: 6),
                  TextField(controller: customNameCtrl, decoration: _fieldDecoration(hint: 'اكتب اسم القطعة المطلوبة'), onChanged: (_) => setSheetState(() {})),
                ],
                const SizedBox(height: 12),
                const Align(alignment: Alignment.centerRight, child: Text('الكمية', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                const SizedBox(height: 6),
                TextField(controller: quantityCtrl, keyboardType: TextInputType.number, decoration: _fieldDecoration()),
                if (openWorkOrders.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  const Align(alignment: Alignment.centerRight, child: Text('ربط بأمر عمل مفتوح (اختياري)', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                  const SizedBox(height: 6),
                  DropdownButtonFormField<String?>(
                    value: selectedWorkOrderId,
                    decoration: _fieldDecoration(),
                    isExpanded: true,
                    items: [
                      const DropdownMenuItem<String?>(value: null, child: Text('بدون ربط')),
                      ...openWorkOrders.map((r) => DropdownMenuItem<String?>(value: r.id, child: Text('${r.equipment} — ${r.description}', overflow: TextOverflow.ellipsis))),
                    ],
                    onChanged: (v) => setSheetState(() => selectedWorkOrderId = v),
                  ),
                ],
                const SizedBox(height: 12),
                CheckboxListTile(
                  value: needsDesign,
                  onChanged: (v) => setSheetState(() => needsDesign = v ?? false),
                  controlAffinity: ListTileControlAffinity.leading,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('تحتاج القطعة تصميمًا قبل توفيرها', style: TextStyle(fontSize: 13)),
                  subtitle: const Text('تذهب أولًا للمصمم لرفع التصميم قبل صرفها', style: TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
                ),
                const Align(alignment: Alignment.centerRight, child: Text('ملاحظات (اختياري)', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                const SizedBox(height: 6),
                TextField(controller: notesCtrl, minLines: 2, maxLines: 3, decoration: _fieldDecoration()),
                if (error != null) ...[
                  const SizedBox(height: 10),
                  InfoNote(text: error!, color: const Color(0xFFB3261E), icon: Icons.error_outline),
                ],
                const SizedBox(height: 18),
                submitting
                    ? const Center(child: Padding(padding: EdgeInsets.all(8), child: CircularProgressIndicator(color: AppColors.inventory)))
                    : PrimaryButton(
                        label: 'إرسال الطلب',
                        color: AppColors.inventory,
                        icon: Icons.send,
                        onPressed: (selectedItemId == null && customNameCtrl.text.trim().isEmpty)
                            ? null
                            : () async {
                                setSheetState(() {
                                  submitting = true;
                                  error = null;
                                });
                                try {
                                  final qty = int.tryParse(quantityCtrl.text.trim()) ?? 1;
                                  await appState.createPartRequest(
                                    itemId: selectedItemId,
                                    itemName: selectedItemId == null ? customNameCtrl.text.trim() : null,
                                    quantity: qty < 1 ? 1 : qty,
                                    workOrderId: selectedWorkOrderId,
                                    notes: notesCtrl.text.trim().isEmpty ? null : notesCtrl.text.trim(),
                                    needsDesign: needsDesign,
                                  );
                                  if (ctx.mounted) Navigator.of(ctx).pop();
                                } catch (e) {
                                  setSheetState(() {
                                    submitting = false;
                                    error = 'تعذّر إرسال الطلب: $e';
                                  });
                                }
                              },
                      ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

InputDecoration _fieldDecoration({String? hint}) {
  return InputDecoration(
    hintText: hint,
    filled: true,
    fillColor: AppColors.surface,
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: const BorderSide(color: AppColors.border)),
    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: const BorderSide(color: AppColors.border)),
  );
}

class _InnerSegment extends StatelessWidget {
  final String label;
  final bool selected;
  final int badge;
  final VoidCallback onTap;

  const _InnerSegment({required this.label, required this.selected, required this.onTap, this.badge = 0});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(9),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(
          color: selected ? AppColors.surface : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
          boxShadow: selected ? [BoxShadow(color: Colors.black.withOpacity(0.08), blurRadius: 3)] : null,
        ),
        alignment: Alignment.center,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 14,
                fontWeight: selected ? FontWeight.bold : FontWeight.w600,
                color: selected ? AppColors.inventory : AppColors.textMuted,
              ),
            ),
            if (badge > 0) ...[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(color: const Color(0xFFB3261E), borderRadius: BorderRadius.circular(999)),
                child: Text(ArabicFormat.number(badge), style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.bold)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PartRequestCard extends StatelessWidget {
  final PartRequest request;
  final bool canManage;
  final bool canDesign;
  final bool canCancel;
  final VoidCallback onDesign;
  final VoidCallback onIssue;
  final VoidCallback onReturn;
  final VoidCallback onCancel;
  final VoidCallback onToPurchase;

  const _PartRequestCard({
    required this.request,
    required this.canManage,
    required this.canDesign,
    required this.canCancel,
    required this.onDesign,
    required this.onIssue,
    required this.onReturn,
    required this.onCancel,
    required this.onToPurchase,
  });

  @override
  Widget build(BuildContext context) {
    final statusInfo = switch (request.status) {
      PartRequestStatus.pendingDesign => (label: 'بانتظار التصميم', color: AppColors.warningText, bg: AppColors.warningBg),
      PartRequestStatus.pendingIssue => (label: 'بانتظار الصرف', color: AppColors.inventory, bg: AppColors.inventory.withOpacity(0.1)),
      PartRequestStatus.issued => (label: 'تم الصرف', color: AppColors.successText, bg: AppColors.successBg),
      PartRequestStatus.returned => (label: 'مرتجع', color: AppColors.textMuted, bg: AppColors.divider),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(color: AppColors.surface, border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('${request.itemName} × ${ArabicFormat.number(request.quantity)}', style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold)),
              ),
              StatusPill(label: statusInfo.label, color: statusInfo.color, background: statusInfo.bg),
            ],
          ),
          const SizedBox(height: 6),
          Text('الطالب: ${request.requestedBy}', style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
          if (request.workOrderId != null)
            Text(
              'البلاغ #${request.workOrderId}${request.workOrderWhere.isEmpty ? '' : ' — ${request.workOrderWhere}'}${request.workOrderDescription == null ? '' : ': ${request.workOrderDescription}'}',
              style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
          if (request.purchaseRequestId != null) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                const Icon(Icons.add_shopping_cart_outlined, size: 16, color: Color(0xFF0E7490)),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'في المشتريات #${request.purchaseRequestId} — ${request.purchaseStageLabel}',
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF0E7490)),
                  ),
                ),
              ],
            ),
          ],
          if (request.notes != null && request.notes!.isNotEmpty) Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(request.notes!, style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
          ),
          if (request.photos.isNotEmpty) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                for (final p in request.photos.take(3))
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsetsDirectional.only(end: 6),
                      child: PhotoThumbnailButton(url: '$kApiOrigin$p', height: 90),
                    ),
                  ),
                for (int i = request.photos.length; i < 3; i++) const Expanded(child: SizedBox()),
              ],
            ),
          ],
          if (request.designFileUrl != null) ...[
            const SizedBox(height: 8),
            PhotoThumbnailButton(url: '$kApiOrigin${request.designFileUrl}', height: 110),
          ],
          if (request.status == PartRequestStatus.pendingDesign && canDesign || request.status == PartRequestStatus.pendingIssue && canManage) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                if (request.status == PartRequestStatus.pendingDesign && canDesign)
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: onDesign,
                      icon: const Icon(Icons.brush_outlined, size: 16),
                      label: const Text('رفع التصميم'),
                    ),
                  ),
                if (request.status == PartRequestStatus.pendingIssue && canManage && request.purchaseRequestId == null) ...[
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: onToPurchase,
                      icon: const Icon(Icons.add_shopping_cart_outlined, size: 16),
                      label: const Text('غير متوفرة: للمشتريات'),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                if (request.status == PartRequestStatus.pendingIssue && canManage)
                  Expanded(
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(backgroundColor: AppColors.inventory, foregroundColor: Colors.white),
                      onPressed: onIssue,
                      icon: const Icon(Icons.outbox_outlined, size: 16),
                      label: const Text('تأكيد الصرف'),
                    ),
                  ),
              ],
            ),
          ],
          if (request.status == PartRequestStatus.issued && canManage) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(onPressed: onReturn, icon: const Icon(Icons.undo, size: 16), label: const Text('إرجاع للمخزون')),
          ],
          if (canCancel && (request.status == PartRequestStatus.pendingDesign || request.status == PartRequestStatus.pendingIssue)) ...[
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(onPressed: onCancel, child: const Text('إلغاء الطلب', style: TextStyle(color: Color(0xFFB3261E), fontSize: 12))),
            ),
          ],
        ],
      ),
    );
  }
}


/// صورة مصغّرة لصنف المخزون (تُفتح بملء الشاشة عند الضغط).
/// يعزل الأرقام والموديلات اللاتينية داخل الاسم العربي حتى لا ينعكس ترتيبها
/// (6004-2Z/C3 كانت تظهر 2Z/C3-6004).
String _isolateCodes(String s) => s.replaceAllMapped(RegExp(r'[0-9A-Za-z][0-9A-Za-z\-/.,×*+ ]*[0-9A-Za-z]'), (m) => '\u2066${m[0]}\u2069');

class _InventoryItemThumb extends StatelessWidget {
  final List<String> urls;
  const _InventoryItemThumb({required this.urls});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(fullscreenDialog: true, builder: (_) => urls.length == 1 ? FullScreenPhotoViewer(url: urls.first) : _PhotoGallery(urls: urls)),
      ),
      child: Stack(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Container(
              width: 64,
              height: 64,
              color: AppColors.border,
              child: Image.network(
                urls.first,
                width: 64,
                height: 64,
                cacheWidth: 192,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const Icon(Icons.image_not_supported_outlined, color: AppColors.textMuted),
              ),
            ),
          ),
          if (urls.length > 1)
            PositionedDirectional(
              bottom: 3,
              end: 3,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(6)),
                child: Text(ArabicFormat.number(urls.length), style: const TextStyle(color: Colors.white, fontSize: 11)),
              ),
            ),
        ],
      ),
    );
  }
}

/// كل صور الصنف بالسحب يمين ويسار.
class _PhotoGallery extends StatefulWidget {
  final List<String> urls;
  const _PhotoGallery({required this.urls});

  @override
  State<_PhotoGallery> createState() => _PhotoGalleryState();
}

class _PhotoGalleryState extends State<_PhotoGallery> {
  final _pages = PageController();
  int _index = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _go(int i) => _pages.animateToPage(i, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);

  @override
  Widget build(BuildContext context) {
    final last = widget.urls.length - 1;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        iconTheme: const IconThemeData(color: Colors.white),
        title: Text('${ArabicFormat.number(_index + 1)} من ${ArabicFormat.number(last + 1)}', style: const TextStyle(color: Colors.white, fontSize: 15)),
        actions: [
          IconButton(tooltip: 'السابقة', icon: const Icon(Icons.navigate_before), onPressed: _index == 0 ? null : () => _go(_index - 1)),
          IconButton(tooltip: 'التالية', icon: const Icon(Icons.navigate_next), onPressed: _index == last ? null : () => _go(_index + 1)),
        ],
      ),
      body: PageView.builder(
        controller: _pages,
        itemCount: widget.urls.length,
        onPageChanged: (i) => setState(() => _index = i),
        itemBuilder: (_, i) => InteractiveViewer(
          maxScale: 4,
          child: Center(
            child: Image.network(widget.urls[i], fit: BoxFit.contain, errorBuilder: (_, __, ___) => const Text('تعذّر تحميل الصورة', style: TextStyle(color: Colors.white70))),
          ),
        ),
      ),
    );
  }
}

class _ExtraPhoto extends StatelessWidget {
  final Widget image;
  final VoidCallback onRemove;
  const _ExtraPhoto({required this.image, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 8),
      child: Stack(
        children: [
          ClipRRect(borderRadius: BorderRadius.circular(10), child: Container(width: 72, height: 72, color: AppColors.surface, child: image)),
          PositionedDirectional(
            top: 2,
            end: 2,
            child: InkWell(
              onTap: onRemove,
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                child: const Icon(Icons.close, size: 16, color: Colors.white, semanticLabel: 'حذف الصورة'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// بطاقة مجموعة أقسام (كهرباء، نيوماتيك…) أو قائمة المكائن.
class _PlaceBox extends StatelessWidget {
  final String? title;
  final int count;
  final List<Widget> children;
  const _PlaceBox({this.title, this.count = 0, required this.children});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: const BorderSide(color: AppColors.border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null)
            Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
              color: AppColors.inventory.withOpacity(0.07),
              child: Row(
                children: [
                  Expanded(child: Text(title!, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold, color: AppColors.inventory))),
                  Text('${ArabicFormat.number(count)} صنف', style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                ],
              ),
            ),
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const Divider(height: 1, color: AppColors.divider),
            children[i],
          ],
        ],
      ),
    );
  }
}

class _PlaceRow extends StatelessWidget {
  final String name;
  final int count;
  final IconData? icon;
  final bool boxed;
  final VoidCallback onTap;
  const _PlaceRow({required this.name, required this.count, this.icon, this.boxed = false, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final row = InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 10, 12),
        child: Row(
          children: [
            if (icon != null) ...[Icon(icon, size: 19, color: AppColors.inventory), const SizedBox(width: 10)],
            Expanded(child: Text(name, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600))),
            Text(ArabicFormat.number(count), style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold, color: count == 0 ? AppColors.textMuted : AppColors.inventory)),
            const SizedBox(width: 4),
            const Icon(Icons.chevron_right, size: 18, color: AppColors.textMuted),
          ],
        ),
      ),
    );
    if (!boxed) return row;
    return Material(
      color: AppColors.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: AppColors.inventory.withOpacity(0.35))),
      child: row,
    );
  }
}

/// اختصار صغير أعلى تصفح المخزون (حركة سريعة، تحتاج مراجعة، منخفضة).
class _ShortcutChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
  const _ShortcutChip({required this.icon, required this.label, this.color = AppColors.inventory, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return ActionChip(
      avatar: Icon(icon, size: 17, color: color),
      label: Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: color)),
      side: BorderSide(color: color.withOpacity(0.35)),
      backgroundColor: AppColors.surface,
      onPressed: onTap,
    );
  }
}

/// حقل اختيار النوع أو المكينة في نموذج الصنف.
class _PlaceField extends StatelessWidget {
  final String label;
  final String emptyLabel;
  final bool isMachine;
  final String? value;

  /// نص الفئة القديم لصنف لم يُربط بقسم بعد — للعرض فقط.
  final String? fallback;
  final ValueChanged<String?> onChanged;
  const _PlaceField({required this.label, required this.emptyLabel, required this.isMachine, required this.value, this.fallback, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final places = context.watch<AppState>().inventoryPlaces;
    final byId = {for (final p in places) p.id: p};
    final current = byId[value];
    final parent = byId[current?.parentId]?.name;
    final text = current == null ? (value == null ? (fallback ?? emptyLabel) : (fallback ?? '…')) : (parent == null ? current.name : '$parent · ${current.name}');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        InkWell(
          borderRadius: BorderRadius.circular(13),
          onTap: places.isEmpty
              ? null
              : () async {
                  final pick = await pickInventoryPlace(context, machines: isMachine, emptyLabel: emptyLabel, currentId: value);
                  if (pick != null) onChanged(pick.place?.id);
                },
          child: InputDecorator(
            decoration: _fieldDecoration(),
            child: Row(
              children: [
                Expanded(child: Text(text, style: TextStyle(color: current == null ? AppColors.textMuted : null))),
                const Icon(Icons.expand_more, size: 20, color: AppColors.textMuted),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
