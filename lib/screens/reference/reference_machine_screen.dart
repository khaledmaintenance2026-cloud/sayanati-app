import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'reference_service.dart';
import 'reference_widgets.dart';

/// صفحة آلة واحدة لقسم واحد (كهرباء أو ميكانيكا): القطع، التعليمات، الكتالوجات.
class ReferenceMachineScreen extends StatefulWidget {
  final ReferenceData data;
  final RefRow machine;
  final String dept;
  final int initialTab;

  const ReferenceMachineScreen({super.key, required this.data, required this.machine, required this.dept, this.initialTab = 0});

  @override
  State<ReferenceMachineScreen> createState() => _ReferenceMachineScreenState();
}

class _ReferenceMachineScreenState extends State<ReferenceMachineScreen> {
  late String _dept = widget.dept;
  String _query = '';

  static const _kindOrder = ['safety', 'operation', 'maintenance', 'fault'];

  List<RefRow> _of(List<RefRow> l) => l.where((r) => r['machine_id'] == widget.machine['id'] && inDept(r, _dept)).toList();

  @override
  Widget build(BuildContext context) {
    final m = widget.machine;
    return ValueListenableBuilder<String>(
      valueListenable: refLang,
      builder: (context, lang, _) {
        final words = searchWords(_query);
        final parts = _of(widget.data.parts);
        final guides = _of(widget.data.guides)..sort((a, b) => _kindOrder.indexOf('${a['kind']}').compareTo(_kindOrder.indexOf('${b['kind']}')));
        final docs = _of(widget.data.docs);
        final shownParts = parts.where((p) => matches(p, words)).toList();
        return Directionality(
          textDirection: lang == 'ar' ? TextDirection.rtl : TextDirection.ltr,
          child: DefaultTabController(
            length: 3,
            initialIndex: widget.initialTab,
            child: Scaffold(
              appBar: AppBar(
                title: Text(pick(m, 'name'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                actions: const [RefLangButton()],
                bottom: TabBar(
                  labelColor: AppColors.maintenance,
                  unselectedLabelColor: AppColors.textMuted,
                  indicatorColor: AppColors.maintenance,
                  tabs: [
                    Tab(text: '${tr('قطع الغيار', 'Parts')} ${parts.length}'),
                    Tab(text: '${tr('التعليمات', 'Guides')} ${guides.length}'),
                    Tab(text: '${tr('الكتالوجات', 'Catalogs')} ${docs.length}'),
                  ],
                ),
              ),
              body: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                    child: SegmentedButton<String>(
                      segments: [
                        ButtonSegment(value: 'elec', icon: const Icon(Icons.bolt, size: 18), label: Text(deptLabel('elec'))),
                        ButtonSegment(value: 'mech', icon: const Icon(Icons.settings_outlined, size: 18), label: Text(deptLabel('mech'))),
                      ],
                      selected: {_dept},
                      onSelectionChanged: (s) => setState(() => _dept = s.first),
                    ),
                  ),
                  Expanded(
                    child: TabBarView(
                      children: [
                        ListView(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                          children: [
                            _MachineInfo(machine: m, dept: _dept),
                            RefSearchField(hint: tr('رقم القطعة أو الاسم أو الرمز', 'Part number, name or position'), onChanged: (v) => setState(() => _query = v)),
                            const SizedBox(height: 10),
                            if (shownParts.isEmpty) RefEmpty(tr('لا توجد قطع.', 'No parts.')),
                            for (final p in shownParts) RefPartCard(part: p),
                          ],
                        ),
                        ListView(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                          children: [
                            if (guides.isEmpty) RefEmpty(tr('لا توجد تعليمات لهذا القسم.', 'No instructions for this department.')),
                            for (final g in guides) RefGuideCard(key: ValueKey(g['id']), guide: g),
                          ],
                        ),
                        ListView(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                          children: [
                            if (docs.isEmpty) RefEmpty(tr('لا توجد كتالوجات لهذا القسم.', 'No catalogs for this department.')),
                            for (final x in docs) RefDocTile(doc: x),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _MachineInfo extends StatelessWidget {
  final RefRow machine;
  final String dept;
  const _MachineInfo({required this.machine, required this.dept});

  @override
  Widget build(BuildContext context) {
    final facts = <String, String>{
      tr('الرمز', 'Code'): '${machine['code'] ?? ''}',
      tr('الشركة المصنعة', 'Manufacturer'): '${machine['maker'] ?? ''}',
      tr('الموديل', 'Model'): '${machine['model'] ?? ''}',
      tr('الرقم التسلسلي', 'Serial'): '${machine['serial'] ?? ''}',
      tr('الموقع', 'Location'): '${machine['location'] ?? ''}',
    }..removeWhere((_, v) => v.isEmpty);
    final notes = pick(machine, 'notes');
    final photo = '${machine['photo'] ?? ''}';
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ExpansionTile(
        shape: const Border(),
        leading: RefPhoto(file: photo, size: 44, dept: dept),
        title: Text(tr('بيانات الآلة', 'Machine data'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final f in facts.entries)
            Padding(padding: const EdgeInsets.only(bottom: 3), child: Text('${f.key}: ${iso('\u2066${f.value}\u2069')}', style: const TextStyle(fontSize: 13))),
          if (notes.isNotEmpty) ...[const SizedBox(height: 6), RefText(notes)],
        ],
      ),
    );
  }
}
