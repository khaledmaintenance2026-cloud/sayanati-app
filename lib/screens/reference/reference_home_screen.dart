import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../theme/app_theme.dart';
import 'reference_assistant_screen.dart';
import 'reference_catalogs.dart';
import 'reference_machine_screen.dart';
import 'reference_service.dart';
import 'reference_widgets.dart';

/// تبويب «مرجع الصيانة»: المكائن وقطعها وتعليماتها وكتالوجاتها، والكهرباء منفصلة عن الميكانيكا.
/// يقرأ من خادم المرجع مباشرة فلا تُدخل البيانات مرتين.
class ReferenceHomeScreen extends StatefulWidget {
  const ReferenceHomeScreen({super.key});

  @override
  State<ReferenceHomeScreen> createState() => _ReferenceHomeScreenState();
}

class _ReferenceHomeScreenState extends State<ReferenceHomeScreen> {
  late Future<ReferenceData> _future;
  ReferenceData? _data;
  String _query = '';
  String? _category;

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

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: refLang,
      builder: (context, lang, _) => Directionality(
        textDirection: lang == 'ar' ? TextDirection.rtl : TextDirection.ltr,
        child: DefaultTabController(
          length: 2,
          child: Scaffold(
            appBar: AppBar(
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
              bottom: TabBar(
                labelColor: AppColors.maintenance,
                unselectedLabelColor: AppColors.textMuted,
                indicatorColor: AppColors.maintenance,
                tabs: [
                  Tab(icon: const Icon(Icons.bolt, size: 20), text: deptLabel('elec')),
                  Tab(icon: const Icon(Icons.settings_outlined, size: 20), text: deptLabel('mech')),
                ],
              ),
            ),
            body: FutureBuilder<ReferenceData>(
              future: _future,
              builder: (context, snap) {
                final d = _data;
                if (d == null) {
                  if (snap.hasError) return RefError(message: '${snap.error}', onRetry: _retry);
                  return const Center(child: CircularProgressIndicator());
                }
                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                      child: RefSearchField(
                        hint: tr('ابحث عن آلة أو قطعة أو عطل…', 'Search machine, part or fault…'),
                        onChanged: (v) => setState(() => _query = v),
                      ),
                    ),
                    Expanded(
                      child: TabBarView(children: [_dept(d, 'elec'), _dept(d, 'mech')]),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _dept(ReferenceData d, String dept) {
    final words = searchWords(_query);
    return RefreshIndicator(
      onRefresh: () async {
        try {
          await _load();
        } catch (e) {
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
        }
      },
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        physics: const AlwaysScrollableScrollPhysics(),
        children: words.isEmpty ? _machines(d, dept) : _results(d, dept, words),
      ),
    );
  }

  List<Widget> _machines(ReferenceData d, String dept) {
    final used = kRefCategories.where((c) => d.machines.any((m) => '${m['category'] ?? ''}' == c)).toList();
    if (d.machines.isEmpty) return [RefEmpty(tr('لم تُضف أي آلة بعد.', 'No machines added yet.'))];
    return [
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                icon: const Icon(Icons.library_books_outlined, size: 20),
                label: Text(tr('الكتالوجات', 'Catalogs')),
                onPressed: () => Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => ReferenceCatalogsScreen(data: d, dept: dept))),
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
        ),
      ),
      if (used.length > 1)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              ChoiceChip(label: Text('${tr('الكل', 'All')} ${d.machines.length}'), selected: _category == null, onSelected: (_) => setState(() => _category = null)),
              for (final c in used)
                ChoiceChip(
                  label: Text('${categoryLabel(c)} ${d.machines.where((m) => '${m['category'] ?? ''}' == c).length}'),
                  selected: _category == c,
                  onSelected: (_) => setState(() => _category = c),
                ),
            ],
          ),
        ),
      for (final c in used.where((c) => _category == null || _category == c)) ...[
        RefHeading(categoryLabel(c)),
        for (final m in d.machines.where((m) => '${m['category'] ?? ''}' == c)) _machineTile(d, m, dept),
      ],
    ];
  }

  Widget _machineTile(ReferenceData d, RefRow m, String dept) {
    int n(List<RefRow> l) => l.where((r) => r['machine_id'] == m['id'] && inDept(r, dept)).length;
    final photo = machineThumb(d, m);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _open(d, m, dept),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              RefPhoto(file: photo, size: 64, dept: dept),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(pick(m, 'name'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                    Text('${m['code'] ?? ''}', style: const TextStyle(color: AppColors.textMuted, fontSize: 12)),
                    const SizedBox(height: 4),
                    Text(
                      '${tr('قطع', 'Parts')} ${n(d.parts)} · ${tr('تعليمات', 'Guides')} ${n(d.guides)} · ${tr('كتالوجات', 'Catalogs')} ${n(d.docs)}',
                      style: const TextStyle(color: AppColors.textSecondary, fontSize: 12.5),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: AppColors.textFaint),
            ],
          ),
        ),
      ),
    );
  }

  void _open(ReferenceData d, RefRow m, String dept, {int tab = 0}) {
    Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => ReferenceMachineScreen(data: d, machine: m, dept: dept, initialTab: tab)));
  }

  List<Widget> _results(ReferenceData d, String dept, List<String> words) {
    RefRow? machineOf(RefRow r) {
      for (final m in d.machines) {
        if (m['id'] == r['machine_id']) return m;
      }
      return null;
    }

    final ms = d.machines.where((m) => matches(m, words)).toList();
    final ps = d.parts.where((p) => p['dept'] == dept && matches(p, words)).take(60).toList();
    final gs = d.guides.where((g) => inDept(g, dept) && matches(g, words)).take(40).toList();
    final ds = d.docs.where((x) => inDept(x, dept) && matches(x, words)).take(40).toList();
    if (ms.isEmpty && ps.isEmpty && gs.isEmpty && ds.isEmpty) return [RefEmpty(tr('لا توجد نتائج', 'No results'))];
    Widget link(RefRow r, int tab) {
      final m = machineOf(r);
      return m == null
          ? const SizedBox.shrink()
          : TextButton(
              onPressed: () => _open(d, m, dept, tab: tab),
              child: Text(pick(m, 'name'), style: const TextStyle(fontSize: 12.5)),
            );
    }

    return [
      if (ms.isNotEmpty) RefHeading(tr('الآلات', 'Machines')),
      for (final m in ms) _machineTile(d, m, dept),
      if (ps.isNotEmpty) RefHeading(tr('قطع الغيار', 'Spare parts')),
      for (final p in ps) ...[RefPartCard(part: p), link(p, 0)],
      if (gs.isNotEmpty) RefHeading(tr('التعليمات', 'Instructions')),
      for (final g in gs) ...[RefGuideCard(guide: g), link(g, 1)],
      if (ds.isNotEmpty) RefHeading(tr('الكتالوجات', 'Catalogs')),
      Wrap(spacing: 12, runSpacing: 12, children: [for (final x in ds) SizedBox(width: 160, height: 262, child: RefDocCard(doc: x))]),
    ];
  }
}
