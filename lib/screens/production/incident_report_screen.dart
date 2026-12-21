import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../models/production.dart';
import '../../services/app_state.dart';
import '../../services/auth_service.dart';
import '../../services/html_report_opener.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';

/// تقرير البلاغات/الأعطال — فلاتر قابلة للجمع: ماكينة (بحث بالكود أو الاسم)، قسم
/// (تعبئة/تغليف/سلفان)، مصنع، خط، فترة أو يوم واحد. البلاغ بدون ماكينة يظهر تحت
/// «عطل عام في الخط»، والبلاغ بدون خط تحت اسم الموقع، ويدخلان في الإجمالي.
/// تصدير Excel (من السيرفر) و PDF (عربي من اليمين لليسار).
class IncidentReportScreen extends StatefulWidget {
  final String? facility;
  const IncidentReportScreen({super.key, this.facility});

  @override
  State<IncidentReportScreen> createState() => _IncidentReportScreenState();
}

const _kAll = '__all__';
const _kNoLineFilter = '__no_line__';
const _statusAr = {
  'open': 'مفتوح',
  'linked': 'محوّل لأمر صيانة',
  'converted': 'محوّل لأمر صيانة',
  'in_progress': 'قيد العمل',
  'closed': 'مغلق',
  'resolved': 'تم الحل',
};

String _fmtMinutes(num? m) {
  if (m == null) return '—';
  final v = m.round();
  if (v >= 60) return '${v ~/ 60} س ${v % 60} د';
  return '$v د';
}

String _ymd(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

class _IncidentReportScreenState extends State<IncidentReportScreen> {
  late String _factory;
  String _lineId = _kAll;
  String _section = _kAll;
  // الماكينة: من قائمة مكائن المصنع/الخط/القسم المختار (أو كل المكائن).
  String _machineId = _kAll;
  String _period = '30'; // today | 7 | 30 | custom | all
  DateTime? _from;
  DateTime? _to;
  String _groupBy = 'machine';

  Map<String, dynamic>? _report;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final locked = context.read<AuthService>().currentUser?.productionFacility;
    _factory = locked ?? _kAll;
    Future.microtask(() {
      final s = context.read<AppState>();
      s.reloadProductionLines();
      s.reloadEquipment();
      _load();
    });
  }

  /// يغيّر فلتر ويعيد تحميل التقرير مباشرة.
  void _set(VoidCallback change) {
    setState(change);
    _load();
  }

  /// مكائن الفلتر الحالي (المصنع والخط والقسم)، مرتبة تعبئة ثم تغليف ثم سلفان ثم بالكود.
  List<Equipment> _machinesFor(AppState state) {
    final lineLoc = {for (final l in state.productionLines) l.id: l.location};
    return state.equipment.where((e) {
      if (!e.active || e.section == null) return false;
      if (_section != _kAll && e.section != _section) return false;
      if (_lineId == _kNoLineFilter) {
        if (e.lineId != null) return false;
      } else if (_lineId != _kAll) {
        if (e.lineId != _lineId) return false;
      }
      if (_factory != _kAll) {
        final loc = e.lineId != null ? lineLoc[e.lineId] : e.factory;
        if (loc == null || !loc.startsWith(_factory)) return false;
      }
      return true;
    }).toList()
      ..sort(compareMachines);
  }

  Map<String, String> _query() {
    final q = <String, String>{};
    if (_factory != _kAll) q['factory'] = _factory;
    if (_lineId == _kNoLineFilter) {
      q['noLine'] = '1';
    } else if (_lineId != _kAll) {
      q['lineId'] = _lineId;
    }
    if (_section != _kAll) q['section'] = _section;
    if (_machineId != _kAll) q['equipmentId'] = _machineId;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    switch (_period) {
      case 'today':
        q['date'] = _ymd(today);
        break;
      case '7':
        q['from'] = _ymd(today.subtract(const Duration(days: 6)));
        q['to'] = _ymd(today);
        break;
      case '30':
        q['from'] = _ymd(today.subtract(const Duration(days: 29)));
        q['to'] = _ymd(today);
        break;
      case 'custom':
        if (_from != null) q['from'] = _ymd(_from!);
        if (_to != null) q['to'] = _ymd(_to!);
        break;
    }
    return q;
  }

  String _filtersText() {
    final parts = <String>[];
    parts.add(_factory == _kAll ? 'كل المصانع' : _factory);
    final lines = context.read<AppState>().productionLines;
    if (_lineId == _kNoLineFilter) {
      parts.add('بدون خط');
    } else if (_lineId != _kAll) {
      final m = lines.where((l) => l.id == _lineId);
      if (m.isNotEmpty) parts.add(m.first.name);
    }
    if (_section != _kAll) parts.add(kMachineSectionNames[_section] ?? _section);
    if (_machineId != _kAll) {
      final m = context.read<AppState>().equipment.where((e) => e.id == _machineId);
      if (m.isNotEmpty) parts.add('ماكينة: ${m.first.label}');
    }
    final q = _query();
    if (q['date'] != null) parts.add('يوم ${q['date']}');
    if (q['from'] != null || q['to'] != null) parts.add('من ${q['from'] ?? '—'} إلى ${q['to'] ?? '—'}');
    if (_period == 'all') parts.add('كل الفترات');
    return parts.join(' • ');
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await context.read<AppState>().fetchIncidentReport(_query());
      if (!mounted) return;
      setState(() {
        _report = r;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'تعذّر تحميل التقرير: $e';
        _loading = false;
      });
    }
  }

  Future<void> _pickDate(bool from) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: (from ? _from : _to) ?? now,
      firstDate: DateTime(2024),
      lastDate: now,
    );
    if (picked == null) return;
    setState(() {
      if (from) {
        _from = picked;
      } else {
        _to = picked;
      }
    });
    _load();
  }

  Future<void> _excel() async {
    final uri = context.read<AppState>().incidentReportExcelUri(_query());
    if (uri == null) return;
    var ok = false;
    try {
      ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تعذّر فتح رابط تنزيل Excel')));
    }
  }

  void _pdf() {
    final r = _report;
    if (r == null) return;
    final html = _buildHtml(r, _filtersText());
    if (kIsWeb) {
      final opened = openHtmlReportInNewTab(html);
      if (!opened) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('منع المتصفح فتح التبويب — اسمح بالنوافذ المنبثقة ثم أعد المحاولة')),
        );
      }
      return;
    }
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => _IncidentReportPdfScreen(html: html)));
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final locked = context.watch<AuthService>().currentUser?.productionFacility;
    final lines = state.productionLines
        .where((l) => l.lineNo != null && (_factory == _kAll || l.location == _factory))
        .toList()
      ..sort((a, b) => a.lineNo!.compareTo(b.lineNo!));
    if (_lineId != _kAll && _lineId != _kNoLineFilter && !lines.any((l) => l.id == _lineId)) _lineId = _kAll;
    final machines = _machinesFor(state);
    if (_machineId != _kAll && !machines.any((e) => e.id == _machineId)) _machineId = _kAll;

    return Scaffold(
      appBar: ScreenTopBar(
        title: 'تقرير البلاغات والأعطال',
        actions: [
          IconButton(
            tooltip: 'تنزيل Excel',
            icon: const Icon(Icons.table_view_outlined, color: AppColors.production),
            onPressed: _report == null ? null : _excel,
          ),
          IconButton(
            tooltip: 'PDF',
            icon: const Icon(Icons.picture_as_pdf_outlined, color: AppColors.production),
            onPressed: _report == null ? null : _pdf,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          _card(
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        value: _factory,
                        isExpanded: true,
                        decoration: _dec('المصنع'),
                        items: [
                          if (locked == null) const DropdownMenuItem(value: _kAll, child: Text('كل المصانع')),
                          for (final f in ['مصنع النساء', 'مصنع الرجال'])
                            if (locked == null || locked == f) DropdownMenuItem(value: f, child: Text(f)),
                        ],
                        onChanged: locked != null ? null : (v) => _set(() {
                          _factory = v ?? _kAll;
                          _lineId = _kAll;
                          _machineId = _kAll;
                        }),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        value: _lineId,
                        isExpanded: true,
                        decoration: _dec('الخط'),
                        items: [
                          const DropdownMenuItem(value: _kAll, child: Text('كل الخطوط')),
                          ...lines.map((l) => DropdownMenuItem(value: l.id, child: Text(l.name))),
                          const DropdownMenuItem(value: _kNoLineFilter, child: Text('بدون خط')),
                        ],
                        onChanged: (v) => _set(() {
                          _lineId = v ?? _kAll;
                          _machineId = _kAll;
                        }),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final e in const [
                      MapEntry(_kAll, 'كل الأقسام'),
                      MapEntry('filling', 'التعبئة'),
                      MapEntry('packing', 'التغليف'),
                      MapEntry('cellophane', 'السلفان'),
                    ])
                      ChoiceChip(
                        label: Text(e.value),
                        selected: _section == e.key,
                        selectedColor: AppColors.production.withOpacity(0.22),
                        onSelected: (_) => _set(() {
                          _section = e.key;
                          _machineId = _kAll;
                        }),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  value: _machineId,
                  isExpanded: true,
                  decoration: _dec('الماكينة'),
                  items: [
                    DropdownMenuItem(value: _kAll, child: Text(machines.isEmpty ? 'لا توجد مكائن لهذا الاختيار' : 'كل المكائن (${machines.length})')),
                    for (final sec in kMachineSectionOrder)
                      if (machines.any((e) => e.section == sec)) ...[
                        DropdownMenuItem<String>(
                          value: '__sec_$sec',
                          enabled: false,
                          child: Text(kMachineSectionNames[sec] ?? sec,
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppColors.production)),
                        ),
                        ...machines.where((e) => e.section == sec).map((e) => DropdownMenuItem<String>(
                              value: e.id,
                              child: Text(e.label, overflow: TextOverflow.ellipsis),
                            )),
                      ],
                  ],
                  onChanged: (v) => _set(() => _machineId = v ?? _kAll),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final e in const [
                      MapEntry('today', 'اليوم'),
                      MapEntry('7', 'آخر ٧ أيام'),
                      MapEntry('30', 'آخر ٣٠ يوم'),
                      MapEntry('custom', 'من تاريخ إلى تاريخ'),
                      MapEntry('all', 'الإجمالي (كل الفترات)'),
                    ])
                      ChoiceChip(
                        label: Text(e.value),
                        selected: _period == e.key,
                        selectedColor: AppColors.production.withOpacity(0.22),
                        onSelected: (_) => _set(() => _period = e.key),
                      ),
                  ],
                ),
                if (_period == 'custom') ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.event_outlined, size: 18),
                          label: Text(_from == null ? 'من تاريخ' : 'من ${_ymd(_from!)}'),
                          onPressed: () => _pickDate(true),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.event_outlined, size: 18),
                          label: Text(_to == null ? 'إلى تاريخ' : 'إلى ${_ymd(_to!)}'),
                          onPressed: () => _pickDate(false),
                        ),
                      ),
                    ],
                  ),
                  const Padding(
                    padding: EdgeInsets.only(top: 4),
                    child: Text('ليوم واحد: اختر نفس التاريخ في الخانتين.',
                        style: TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
                  ),
                ],
                const SizedBox(height: 12),
                PrimaryButton(
                  label: _loading ? 'جاري التحميل…' : 'عرض التقرير',
                  color: AppColors.production,
                  icon: Icons.search,
                  onPressed: _loading ? null : _load,
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (_error != null) InfoNote(text: _error!, color: const Color(0xFFB3261E), icon: Icons.error_outline),
          if (_loading && _report == null) const Padding(padding: EdgeInsets.all(30), child: Center(child: CircularProgressIndicator())),
          if (_report != null) ..._results(_report!),
        ],
      ),
    );
  }

  List<Widget> _results(Map<String, dynamic> r) {
    final s = (r['summary'] as Map).cast<String, dynamic>();
    final incidents = (r['incidents'] as List).cast<Map>();
    final top = (s['top_machines'] as List).cast<Map>();
    final groups = (r[_groupBy == 'machine' ? 'by_machine' : _groupBy == 'section' ? 'by_section' : 'by_line'] as List).cast<Map>();
    return [
      Row(
        children: [
          _stat('عدد البلاغات', '${s['count']}'),
          const SizedBox(width: 8),
          _stat('إجمالي وقت التوقف', _fmtMinutes(s['total_downtime_minutes'] as num?)),
          const SizedBox(width: 8),
          _stat('متوسط وقت الإصلاح', _fmtMinutes(s['avg_repair_minutes'] as num?)),
        ],
      ),
      if ((s['open_downtime_count'] as num? ?? 0) > 0)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text('${s['open_downtime_count']} بلاغ توقفه ما زال مستمرًا (غير محسوب في الإجمالي)',
              style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
        ),
      const SizedBox(height: 12),
      if (top.isNotEmpty)
        _card(Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('أكثر المكائن أعطالًا', style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            for (final g in top)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(children: [
                  Expanded(child: Text('${g['name']}', style: const TextStyle(fontSize: 13))),
                  Text('${g['count']} بلاغ', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                ]),
              ),
          ],
        )),
      const SizedBox(height: 12),
      _card(Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 6,
            children: [
              for (final e in const [MapEntry('machine', 'حسب الماكينة'), MapEntry('section', 'حسب القسم'), MapEntry('line', 'حسب الخط')])
                ChoiceChip(
                  label: Text(e.value),
                  selected: _groupBy == e.key,
                  selectedColor: AppColors.production.withOpacity(0.22),
                  onSelected: (_) => setState(() => _groupBy = e.key),
                ),
            ],
          ),
          const SizedBox(height: 8),
          for (final g in groups)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(children: [
                Expanded(child: Text('${g['name']}', style: const TextStyle(fontSize: 13))),
                Text('${g['count']} بلاغ • ${_fmtMinutes(g['downtime_minutes'] as num?)}',
                    style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted)),
              ]),
            ),
          if (groups.isEmpty) const Text('لا توجد بلاغات بهذه الفلاتر', style: TextStyle(color: AppColors.textMuted)),
        ],
      )),
      const SizedBox(height: 12),
      Text('البلاغات (${incidents.length})', style: const TextStyle(fontWeight: FontWeight.bold)),
      const SizedBox(height: 6),
      for (final i in incidents.take(300)) _incidentTile(i.cast<String, dynamic>()),
      if (incidents.length > 300)
        const Padding(
          padding: EdgeInsets.all(8),
          child: Text('يظهر أول ٣٠٠ بلاغ هنا — الباقي في ملف Excel / PDF', style: TextStyle(color: AppColors.textMuted)),
        ),
    ];
  }

  Widget _incidentTile(Map<String, dynamic> i) {
    final date = DateTime.tryParse('${i['reported_at']}')?.toLocal();
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: AppColors.surface, border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(14)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${i['machine_label']}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5)),
          const SizedBox(height: 2),
          Text(
            [
              if (date != null) '${_ymd(date)} ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}',
              '${i['location_name']}',
              if (i['section_name'] != null) '${i['section_name']}',
            ].join(' • '),
            style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
          ),
          const SizedBox(height: 4),
          Text('${i['description'] ?? ''}', style: const TextStyle(fontSize: 13)),
          if ((i['action'] ?? '').toString().isNotEmpty)
            Text('الإجراء: ${i['action']}', style: const TextStyle(fontSize: 12.5)),
          const SizedBox(height: 2),
          Text(
            [
              if (i['technicians'] != null) 'الفني: ${i['technicians']}',
              'التوقف: ${i['downtime_open'] == true ? 'مستمر' : _fmtMinutes(i['downtime_minutes'] as num?)}',
              'الحالة: ${_statusAr[i['status']] ?? i['status'] ?? ''}',
            ].join(' • '),
            style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }

  Widget _stat(String label, String value) => Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
          decoration: BoxDecoration(color: AppColors.surface, border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(14)),
          child: Column(children: [
            Text(value, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppColors.production)),
            const SizedBox(height: 2),
            Text(label, textAlign: TextAlign.center, style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
          ]),
        ),
      );

  Widget _card(Widget child) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: AppColors.surface, border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(16)),
        child: child,
      );

  InputDecoration _dec(String label, {String? hint}) => InputDecoration(
        labelText: label,
        hintText: hint,
        filled: true,
        fillColor: AppColors.background,
        isDense: true,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: AppColors.border)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: AppColors.border)),
      );
}

String _esc(Object? v) => const HtmlEscape().convert('${v ?? ''}');

/// صفحة HTML للتقرير (عربي، من اليمين لليسار) — تتحول لـ PDF.
String _buildHtml(Map<String, dynamic> r, String filters) {
  final s = (r['summary'] as Map).cast<String, dynamic>();
  final rows = (r['incidents'] as List).cast<Map>();
  final b = StringBuffer();
  b.write('<!DOCTYPE html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><title>تقرير البلاغات والأعطال</title><style>'
      '@page{size:A4 landscape;margin:12mm}body{font-family:Tahoma,Arial,sans-serif;direction:rtl;font-size:11px;color:#1d2430}'
      'h1{font-size:18px;margin:0 0 4px}h2{font-size:13px;margin:14px 0 6px}.f{color:#5b6572;margin-bottom:10px}'
      '.s{display:flex;gap:8px}.s div{flex:1;border:1px solid #c9cfd8;border-radius:6px;padding:6px;text-align:center}.s b{display:block;font-size:15px}'
      'table{width:100%;border-collapse:collapse}th{background:#1f4e79;color:#fff}th,td{border:1px solid #c9cfd8;padding:4px;text-align:right;vertical-align:top}'
      'tr:nth-child(even) td{background:#f4f6f9}</style></head><body>');
  b.write('<h1>تقرير البلاغات والأعطال</h1><div class="f">${_esc(filters)}</div>');
  b.write('<div class="s"><div><b>${_esc(s['count'])}</b>عدد البلاغات</div>'
      '<div><b>${_esc(_fmtMinutes(s['total_downtime_minutes'] as num?))}</b>إجمالي وقت التوقف</div>'
      '<div><b>${_esc(_fmtMinutes(s['avg_repair_minutes'] as num?))}</b>متوسط وقت الإصلاح</div></div>');
  final top = (s['top_machines'] as List).cast<Map>();
  if (top.isNotEmpty) {
    b.write('<h2>أكثر المكائن أعطالًا</h2><table><tr><th>الماكينة</th><th>عدد البلاغات</th><th>وقت التوقف</th></tr>');
    for (final g in top) {
      b.write('<tr><td>${_esc(g['name'])}</td><td>${_esc(g['count'])}</td><td>${_esc(_fmtMinutes(g['downtime_minutes'] as num?))}</td></tr>');
    }
    b.write('</table>');
  }
  for (final e in const [MapEntry('by_section', 'حسب القسم'), MapEntry('by_line', 'حسب الخط')]) {
    b.write('<h2>${e.value}</h2><table><tr><th></th><th>عدد البلاغات</th><th>وقت التوقف</th></tr>');
    for (final g in (r[e.key] as List).cast<Map>()) {
      b.write('<tr><td>${_esc(g['name'])}</td><td>${_esc(g['count'])}</td><td>${_esc(_fmtMinutes(g['downtime_minutes'] as num?))}</td></tr>');
    }
    b.write('</table>');
  }
  b.write('<h2>البلاغات</h2><table><tr><th>التاريخ</th><th>الخط</th><th>القسم</th><th>الماكينة</th><th>وصف العطل</th>'
      '<th>الإجراء</th><th>الفني</th><th>مدة التوقف</th><th>الحالة</th></tr>');
  for (final i in rows) {
    final d = DateTime.tryParse('${i['reported_at']}')?.toLocal();
    final date = d == null ? '' : '${_ymd(d)} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    b.write('<tr><td>${_esc(date)}</td><td>${_esc(i['location_name'])}</td><td>${_esc(i['section_name'])}</td>'
        '<td>${_esc(i['machine_label'])}</td><td>${_esc(i['description'])}</td><td>${_esc(i['action'])}</td>'
        '<td>${_esc(i['technicians'])}</td><td>${_esc(i['downtime_open'] == true ? 'مستمر' : _fmtMinutes(i['downtime_minutes'] as num?))}</td>'
        '<td>${_esc(_statusAr[i['status']] ?? i['status'])}</td></tr>');
  }
  b.write('</table></body></html>');
  return b.toString();
}

/// أندرويد: تحويل HTML إلى PDF للطباعة والمشاركة (نفس آلية تقارير الإجازات).
class _IncidentReportPdfScreen extends StatelessWidget {
  final String html;
  const _IncidentReportPdfScreen({required this.html});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const ScreenTopBar(title: 'تقرير البلاغات — PDF'),
      body: PdfPreview(
        build: (format) async {
          dynamic target = format;
          try {
            target = (format as dynamic).landscape;
          } catch (_) {}
          final Uint8List bytes =
              await Printing.convertHtml(format: target, html: html).timeout(const Duration(seconds: 30));
          return bytes;
        },
        allowSharing: true,
        allowPrinting: true,
        canChangeOrientation: false,
        canChangePageFormat: false,
        pdfFileName: 'incident-report.pdf',
      ),
    );
  }
}
