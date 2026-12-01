import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../theme/app_theme.dart';
import 'reference_assistant_screen.dart';
import 'reference_catalogs.dart';
import 'reference_machine_screen.dart';
import 'reference_service.dart';
import 'reference_widgets.dart';

/// تبويب «مرجع الصيانة»: المكائن بصورها وقائمتها الجانبية، والكهرباء منفصلة عن الميكانيكا.
/// يقرأ من خادم المرجع مباشرة فلا تُدخل البيانات مرتين.
class ReferenceHomeScreen extends StatefulWidget {
  const ReferenceHomeScreen({super.key});

  @override
  State<ReferenceHomeScreen> createState() => _ReferenceHomeScreenState();
}

class _ReferenceHomeScreenState extends State<ReferenceHomeScreen> {
  final _scaffold = GlobalKey<ScaffoldState>();
  late Future<ReferenceData> _future;
  ReferenceData? _data;
  String _query = '';
  String? _category;
  String _dept = 'elec';
  bool _sideOpen = true;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<ReferenceData> _load() async {
    final d = await ReferenceService.instance.load();
    if (mounted) setState(() => _data = d);
    return d;
  }

  void _retry() => setState(() => _future = _load());

  Future<void> _refresh() async {
    try {
      await _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Widget _side(ReferenceData d, VoidCallback close, {required bool drawer}) => RefMachineSide(
        data: d,
        dept: _dept,
        currentId: null,
        onClose: close,
        onAllLabel: tr('كل الكتالوجات', 'All catalogs'),
        onAll: () {
          if (drawer) close();
          _openCatalogs(d);
        },
        onSelect: (m) {
          if (drawer) close();
          _open(d, m);
        },
      );

  void _openCatalogs(ReferenceData d) => Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => ReferenceCatalogsScreen(data: d, dept: _dept)));

  void _open(ReferenceData d, RefRow m, {int tab = 0}) =>
      Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => ReferenceMachineScreen(data: d, machine: m, dept: _dept, initialTab: tab)));

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: refLang,
      builder: (context, lang, _) => Directionality(
        textDirection: lang == 'ar' ? TextDirection.rtl : TextDirection.ltr,
        child: LayoutBuilder(
          builder: (context, box) {
            final wide = box.maxWidth >= kRefWide;
            final d = _data;
            return Scaffold(
              key: _scaffold,
              drawer: wide || d == null ? null : Drawer(child: _side(d, () => _scaffold.currentState?.closeDrawer(), drawer: true)),
              appBar: AppBar(
                leading: const BackButton(),
                title: Text(tr('مرجع الصيانة', 'Maintenance Reference'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
                actions: [
                  const RefLangButton(),
                  ValueListenableBuilder<String?>(
                    valueListenable: ReferenceService.instance.level,
                    builder: (context, level, _) => level == 'edit' || level == 'manage'
                        ? IconButton(
                            tooltip: tr('التعديل وإدارة الفريق من الموقع', 'Edit and manage the team on the website'),
                            icon: const Icon(Icons.edit_note),
                            onPressed: () => launchUrl(Uri.parse(kReferenceBaseUrl), mode: LaunchMode.externalApplication),
                          )
                        : const SizedBox.shrink(),
                  ),
                ],
              ),
              body: FutureBuilder<ReferenceData>(
                future: _future,
                builder: (context, snap) {
                  if (d == null) {
                    if (snap.hasError) return RefError(message: '${snap.error}', onRetry: _retry);
                    return const Center(child: CircularProgressIndicator());
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (wide && _sideOpen) ...[
                        SizedBox(width: 290, child: _side(d, () => setState(() => _sideOpen = false), drawer: false)),
                        const VerticalDivider(width: 1, color: AppColors.border),
                      ],
                      Expanded(child: RefreshIndicator(onRefresh: _refresh, child: _content(d, wide))),
                    ],
                  );
                },
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _content(ReferenceData d, bool wide) {
    final words = searchWords(_query);
    return LayoutBuilder(
      builder: (context, box) {
        // عرض القراءة محدود على الشاشات الكبيرة كي لا تتمدد البطاقات.
        final side = box.maxWidth > 1232 ? (box.maxWidth - 1200) / 2 : 16.0;
        Widget pad(Widget child) => SliverPadding(padding: EdgeInsets.symmetric(horizontal: side), sliver: child);
        return CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            pad(SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: 14, bottom: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (!wide || !_sideOpen)
                          OutlinedButton.icon(
                            icon: const Icon(Icons.menu, size: 20),
                            label: Text(tr('قائمة المكائن', 'Machine list')),
                            onPressed: wide ? () => setState(() => _sideOpen = true) : () => _scaffold.currentState?.openDrawer(),
                          ),
                        RefDeptSwitch(dept: _dept, onChanged: (x) => setState(() => _dept = x)),
                        FilledButton.icon(
                          icon: const Icon(Icons.library_books_outlined, size: 20),
                          label: Text(tr('الكتالوجات', 'Catalogs')),
                          onPressed: () => _openCatalogs(d),
                        ),
                        if (d.ai)
                          FilledButton.icon(
                            style: FilledButton.styleFrom(backgroundColor: AppColors.inventory),
                            icon: const Icon(Icons.auto_awesome, size: 20),
                            label: Text(tr('المساعد الذكي', 'Assistant')),
                            onPressed: () => Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => ReferenceAssistantScreen(data: d))),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    RefSearchField(hint: tr('ابحث عن آلة أو قطعة أو عطل…', 'Search machine, part or fault…'), onChanged: (v) => setState(() => _query = v)),
                    if (words.isEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: _chips(d)),
                  ],
                ),
              ),
            )),
            if (words.isEmpty)
              for (final s in _machines(d)) pad(s)
            else
              pad(SliverList.list(children: _results(d, words))),
            const SliverToBoxAdapter(child: SizedBox(height: 40)),
          ],
        );
      },
    );
  }

  List<RefRow> _inCat(ReferenceData d, String c) => d.machines.where((m) => '${m['category'] ?? ''}' == c).toList();

  Widget _chips(ReferenceData d) {
    final used = kRefCategories.where((c) => _inCat(d, c).isNotEmpty).toList();
    if (used.length < 2) return const SizedBox.shrink();
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: [
        ChoiceChip(label: Text('${tr('الكل', 'All')} ${d.machines.length}'), selected: _category == null, onSelected: (_) => setState(() => _category = null)),
        for (final c in used) ChoiceChip(label: Text('${categoryLabel(c)} ${_inCat(d, c).length}'), selected: _category == c, onSelected: (_) => setState(() => _category = c)),
      ],
    );
  }

  List<Widget> _machines(ReferenceData d) {
    if (d.machines.isEmpty) return [SliverToBoxAdapter(child: RefEmpty(tr('لم تُضف أي آلة بعد.', 'No machines added yet.')))];
    final list = [
      for (final c in kRefCategories)
        if (_category == null || _category == c) ..._inCat(d, c),
    ];
    return [
      SliverPadding(
        padding: const EdgeInsets.only(top: 8),
        sliver: SliverGrid(
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 330, mainAxisExtent: 296, crossAxisSpacing: 14, mainAxisSpacing: 14),
          delegate: SliverChildBuilderDelegate((_, i) => _card(d, list[i]), childCount: list.length),
        ),
      ),
    ];
  }

  Widget _card(ReferenceData d, RefRow m) {
    int n(List<RefRow> l) => l.where((r) => r['machine_id'] == m['id'] && inDept(r, _dept)).length;
    final photo = machineThumb(d, m);
    final own = '${m['photo'] ?? ''}'.isNotEmpty;
    final icon = Center(child: Icon(_dept == 'elec' ? Icons.bolt : Icons.settings_outlined, size: 44, color: AppColors.textFaint));
    Widget count(IconData i, String label, int v) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [Icon(i, size: 15, color: AppColors.textMuted), const SizedBox(width: 3), Text('$label $v', style: const TextStyle(fontSize: 12, color: AppColors.textSecondary))],
        );
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _open(d, m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(
                    color: photo.isEmpty ? AppColors.divider : Colors.white,
                    child: photo.isEmpty
                        ? icon
                        : Image.network(ReferenceService.instance.fileUrl(photo), fit: own ? BoxFit.cover : BoxFit.contain, errorBuilder: (_, __, ___) => icon),
                  ),
                  PositionedDirectional(
                    top: 8,
                    start: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                      decoration: BoxDecoration(color: AppColors.maintenance, borderRadius: BorderRadius.circular(6)),
                      child: Text(categoryLabel('${m['category'] ?? ''}'), style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.bold)),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: AppColors.border),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                    decoration: BoxDecoration(color: AppColors.background, border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(5)),
                    child: Text('${m['code'] ?? ''}', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppColors.textSecondary)),
                  ),
                  const SizedBox(height: 6),
                  SizedBox(
                    height: 44,
                    child: Text(pick(m, 'name'), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, height: 1.4)),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 12,
                    runSpacing: 4,
                    children: [
                      count(Icons.build_outlined, tr('قطع', 'Parts'), n(d.parts)),
                      count(Icons.checklist, tr('تعليمات', 'Guides'), n(d.guides)),
                      count(Icons.menu_book_outlined, tr('كتالوجات', 'Catalogs'), n(d.docs)),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _results(ReferenceData d, List<String> words) {
    RefRow? machineOf(RefRow r) {
      for (final m in d.machines) {
        if (m['id'] == r['machine_id']) return m;
      }
      return null;
    }

    final ms = d.machines.where((m) => matches(m, words)).toList();
    final ps = d.parts.where((p) => p['dept'] == _dept && matches(p, words)).take(60).toList();
    final gs = d.guides.where((g) => inDept(g, _dept) && matches(g, words)).take(40).toList();
    final ds = d.docs.where((x) => inDept(x, _dept) && matches(x, words)).take(40).toList();
    if (ms.isEmpty && ps.isEmpty && gs.isEmpty && ds.isEmpty) return [RefEmpty(tr('لا توجد نتائج', 'No results'))];
    Widget link(RefRow r, int tab) {
      final m = machineOf(r);
      return m == null ? const SizedBox.shrink() : TextButton(onPressed: () => _open(d, m, tab: tab), child: Text(pick(m, 'name'), style: const TextStyle(fontSize: 12.5)));
    }

    return [
      if (ms.isNotEmpty) ...[
        RefHeading(tr('الآلات', 'Machines')),
        Wrap(spacing: 14, runSpacing: 14, children: [for (final m in ms) SizedBox(width: 290, height: 296, child: _card(d, m))]),
      ],
      if (ps.isNotEmpty) ...[
        RefHeading(tr('قطع الغيار', 'Spare parts')),
        RefColumns(children: [for (final p in ps) Column(crossAxisAlignment: CrossAxisAlignment.start, children: [RefPartCard(part: p), link(p, 0)])]),
      ],
      if (gs.isNotEmpty) RefHeading(tr('التعليمات', 'Instructions')),
      for (final g in gs) ...[RefGuideCard(guide: g), link(g, 1)],
      if (ds.isNotEmpty) ...[
        RefHeading(tr('الكتالوجات', 'Catalogs')),
        Wrap(spacing: 12, runSpacing: 12, children: [for (final x in ds) SizedBox(width: 170, height: 262, child: RefDocCard(doc: x))]),
      ],
    ];
  }
}
