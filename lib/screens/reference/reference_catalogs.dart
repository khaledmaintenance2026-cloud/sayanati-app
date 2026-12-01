import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'reference_service.dart';
import 'reference_widgets.dart';

/// العرض الذي تظهر عنده قائمة المكائن لوحة جانبية ثابتة؛ وأصغر منه تنسدل من الجانب.
const double kRefWide = 900;

/// صورة الآلة، وإن لم توجد فغلاف أول كتالوج لها.
String machineThumb(ReferenceData d, RefRow m) {
  final photo = '${m['photo'] ?? ''}';
  if (photo.isNotEmpty) return photo;
  for (final x in d.docs) {
    final c = '${x['cover'] ?? ''}';
    if (x['machine_id'] == m['id'] && c.isNotEmpty) return c;
  }
  return '';
}

/// قائمة المكائن الجانبية: الفئات تُفتح وتُطوى، وكل آلة بصورتها.
class RefMachineSide extends StatelessWidget {
  final ReferenceData data;
  final Object? currentId;
  final String dept;
  final VoidCallback? onAll;
  final String? onAllLabel;
  final ValueChanged<RefRow> onSelect;
  final VoidCallback onClose;
  const RefMachineSide({super.key, required this.data, required this.currentId, required this.dept, this.onAll, this.onAllLabel, required this.onSelect, required this.onClose});

  @override
  Widget build(BuildContext context) {
    List<RefRow> inCat(String c) => data.machines.where((m) => '${m['category'] ?? ''}' == c).toList();
    return Material(
      color: AppColors.surface,
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 24),
          children: [
            Row(
              children: [
                const SizedBox(width: 8),
                Expanded(child: Text(tr('قائمة المكائن', 'Machine list'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15))),
                IconButton(tooltip: tr('إغلاق القائمة', 'Close list'), icon: const Icon(Icons.close, size: 20), onPressed: onClose),
              ],
            ),
            if (onAll != null)
              ListTile(
                dense: true,
                selected: currentId == null && onAllLabel == null,
                selectedTileColor: AppColors.divider,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                leading: const Icon(Icons.library_books_outlined),
                title: Text(onAllLabel ?? tr('كل الكتالوجات', 'All catalogs'), style: const TextStyle(fontWeight: FontWeight.bold)),
                onTap: onAll,
              ),
            for (final c in kRefCategories)
              if (inCat(c).isNotEmpty)
                ExpansionTile(
                  key: PageStorageKey('ref-side-$c'),
                  initiallyExpanded: true,
                  shape: const Border(),
                  tilePadding: const EdgeInsets.symmetric(horizontal: 8),
                  title: Text('${categoryLabel(c)} ${inCat(c).length}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5)),
                  children: [
                    for (final m in inCat(c))
                      ListTile(
                        dense: true,
                        selected: m['id'] == currentId,
                        selectedTileColor: AppColors.divider,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        leading: RefPhoto(file: machineThumb(data, m), size: 46, dept: dept),
                        title: Text(pick(m, 'name'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                        subtitle: Text('${m['code'] ?? ''}', style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
                        onTap: () => onSelect(m),
                      ),
                  ],
                ),
          ],
        ),
      ),
    );
  }
}

/// بطاقة كتالوج بصورة غلافه.
class RefDocCard extends StatelessWidget {
  final RefRow doc;
  const RefDocCard({super.key, required this.doc});

  @override
  Widget build(BuildContext context) {
    final name = '${doc['filename'] ?? ''}';
    final ext = name.contains('.') ? name.split('.').last.toUpperCase() : '';
    final size = (doc['size'] as num?) ?? 0;
    final lang = doc['lang'] == 'ar' ? tr('عربي', 'Arabic') : doc['lang'] == 'en' ? tr('إنجليزي', 'English') : '';
    final cover = '${doc['cover'] ?? ''}';
    final icon = Center(child: Icon(docKindIcon('${doc['kind'] ?? ''}'), size: 46, color: AppColors.textFaint));
    final mb = size >= 1e6 ? '${(size / 1e6).toStringAsFixed(1)} MB' : '${(size / 1e3).ceil()} KB';
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => openRefDoc(context, doc),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(
                    color: Colors.white,
                    child: cover.isEmpty ? icon : Image.network(ReferenceService.instance.fileUrl(cover), fit: BoxFit.contain, errorBuilder: (_, __, ___) => icon),
                  ),
                  PositionedDirectional(
                    bottom: 8,
                    start: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(color: AppColors.maintenance, borderRadius: BorderRadius.circular(5)),
                      child: Text(ext.length > 4 ? ext.substring(0, 4) : ext, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: AppColors.border),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    height: 40,
                    child: Text(pick(doc, 'title'), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, height: 1.4)),
                  ),
                  Text(
                    iso([if (lang.isNotEmpty) lang, '\u2066$mb\u2069', if (doc['dept'] == 'both') tr('مشترك', 'Shared')].join(' · ')),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// كتالوجات مجمّعة: حسب النوع لآلة واحدة، أو حسب الآلة لكل المكائن. تُستخدم داخل CustomScrollView.
List<Widget> refDocSlivers(List<MapEntry<String, List<RefRow>>> groups) => [
      for (final g in groups) ...[
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverToBoxAdapter(child: RefHeading('${g.key}  (${g.value.length})')),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          sliver: SliverGrid(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 220, mainAxisExtent: 262, crossAxisSpacing: 12, mainAxisSpacing: 12),
            delegate: SliverChildBuilderDelegate((_, i) => RefDocCard(doc: g.value[i]), childCount: g.value.length),
          ),
        ),
      ],
      const SliverToBoxAdapter(child: SizedBox(height: 24)),
    ];

List<MapEntry<String, List<RefRow>>> docsByKind(List<RefRow> docs) => [
      for (final k in kDocKinds)
        if (docs.any((d) => docKindOf(d) == k)) MapEntry(docKindLabel(k), docs.where((d) => docKindOf(d) == k).toList()),
    ];

/// صفحة الكتالوجات: قائمة المكائن في الجانب، وأغلفة الكتالوجات في الوسط.
class ReferenceCatalogsScreen extends StatefulWidget {
  final ReferenceData data;
  final String dept;
  const ReferenceCatalogsScreen({super.key, required this.data, required this.dept});

  @override
  State<ReferenceCatalogsScreen> createState() => _ReferenceCatalogsScreenState();
}

class _ReferenceCatalogsScreenState extends State<ReferenceCatalogsScreen> {
  final _scaffold = GlobalKey<ScaffoldState>();
  late String _dept = widget.dept;
  RefRow? _machine;
  String _query = '';
  bool _sideOpen = true;

  List<MapEntry<String, List<RefRow>>> _groups() {
    final words = searchWords(_query);
    final docs = widget.data.docs.where((x) => inDept(x, _dept) && (_machine == null || x['machine_id'] == _machine!['id']) && matches(x, words)).toList();
    if (_machine != null) return docsByKind(docs);
    return [
      for (final c in kRefCategories)
        for (final m in widget.data.machines.where((m) => '${m['category'] ?? ''}' == c))
          if (docs.any((x) => x['machine_id'] == m['id']))
            MapEntry(pick(m, 'name'), [
              for (final k in kDocKinds) ...docs.where((x) => x['machine_id'] == m['id'] && docKindOf(x) == k),
            ]),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: refLang,
      builder: (context, lang, _) => Directionality(
        textDirection: lang == 'ar' ? TextDirection.rtl : TextDirection.ltr,
        child: LayoutBuilder(
          builder: (context, box) {
            final wide = box.maxWidth >= kRefWide;
            RefMachineSide side(VoidCallback close, {required bool drawer}) => RefMachineSide(
                  data: widget.data,
                  dept: _dept,
                  currentId: _machine?['id'],
                  onClose: close,
                  onAll: () {
                    setState(() => _machine = null);
                    if (drawer) close();
                  },
                  onSelect: (m) {
                    setState(() => _machine = m);
                    if (drawer) close();
                  },
                );
            final groups = _groups();
            return Scaffold(
              key: _scaffold,
              drawer: wide ? null : Drawer(child: side(() => _scaffold.currentState?.closeDrawer(), drawer: true)),
              appBar: AppBar(
                leading: const BackButton(),
                title: Text(tr('الكتالوجات', 'Catalogs'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
                actions: const [RefLangButton()],
              ),
              body: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (wide && _sideOpen) ...[
                    SizedBox(width: 290, child: side(() => setState(() => _sideOpen = false), drawer: false)),
                    const VerticalDivider(width: 1, color: AppColors.border),
                  ],
                  Expanded(
                    child: CustomScrollView(
                      slivers: [
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                          sliver: SliverToBoxAdapter(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: 10,
                                  runSpacing: 8,
                                  children: [
                                    if (!wide || !_sideOpen)
                                      OutlinedButton.icon(
                                        icon: const Icon(Icons.menu, size: 20),
                                        label: Text(tr('قائمة المكائن', 'Machine list')),
                                        onPressed: wide ? () => setState(() => _sideOpen = true) : () => _scaffold.currentState?.openDrawer(),
                                      ),
                                    RefDeptSwitch(dept: _dept, onChanged: (d) => setState(() => _dept = d)),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                RefSearchField(hint: tr('ابحث في الكتالوجات…', 'Search catalogs…'), onChanged: (v) => setState(() => _query = v)),
                                if (_machine != null)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 12),
                                    child: Text(pick(_machine!, 'name'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        if (groups.isEmpty) SliverToBoxAdapter(child: RefEmpty(tr('لا توجد كتالوجات.', 'No catalogs.'))),
                        ...refDocSlivers(groups),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
