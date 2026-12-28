import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../services/api_client.dart';
import '../../services/arabic_format.dart';
import '../../services/constants.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';

/// شركات الصيانة الوقائية (طلب خالد 2026-12-28): الشركات الخارجية مقسّمة حسب
/// النوع (مكيفات، كمبروسرات، طابعات...) مع موعد زيارة كل شركة، بلا عقود. عند
/// «تمت الزيارة»: بيان العمل إجباري وصور الفاتورة اختيارية. السيرفر: routes/pmCompanies.js، وهو من يحدد صلاحية التعديل.
const Color _danger = Color(0xFFB3261E);

class PmType {
  final String id;
  final String name;
  const PmType(this.id, this.name);
}

class PmCompany {
  final String id;
  final String name;
  final String? contactName;
  final String? phone;
  final String? notes;
  final DateTime? nextVisit;
  final DateTime? lastVisit;
  final int? repeatMonths;

  /// الأيام الباقية بتوقيت السعودية (من السيرفر). سالب = متأخرة.
  final int? daysLeft;
  final List<String> typeIds;
  final int visitsCount;

  const PmCompany({
    required this.id,
    required this.name,
    this.contactName,
    this.phone,
    this.notes,
    this.nextVisit,
    this.lastVisit,
    this.repeatMonths,
    this.daysLeft,
    this.typeIds = const [],
    this.visitsCount = 0,
  });

  factory PmCompany.fromApi(Map<String, dynamic> d) => PmCompany(
        id: d['id'].toString(),
        name: (d['name'] as String?) ?? '',
        contactName: d['contact_name'] as String?,
        phone: d['phone'] as String?,
        notes: d['notes'] as String?,
        nextVisit: DateTime.tryParse('${d['next_visit_date']}'),
        lastVisit: DateTime.tryParse('${d['last_visit_date']}'),
        repeatMonths: int.tryParse('${d['repeat_months']}'),
        daysLeft: int.tryParse('${d['days_left']}'),
        typeIds: [for (final t in (d['type_ids'] as List? ?? const [])) t.toString()],
        visitsCount: int.tryParse('${d['visits_count']}') ?? 0,
      );
}

String _isoDay(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

String _days(int n) {
  if (n == 1) return 'يوم';
  if (n == 2) return 'يومين';
  return '${ArabicFormat.number(n)} ${n <= 10 ? 'أيام' : 'يومًا'}';
}

const Map<int?, String> _repeatLabels = {
  null: 'بدون تكرار',
  1: 'كل شهر',
  2: 'كل شهرين',
  3: 'كل ٣ أشهر',
  4: 'كل ٤ أشهر',
  6: 'كل ٦ أشهر',
  12: 'كل سنة',
};

String _repeatLabel(int? m) => _repeatLabels[m] ?? 'كل ${ArabicFormat.number(m!)} شهرًا';

class PmCompaniesScreen extends StatefulWidget {
  const PmCompaniesScreen({super.key});

  @override
  State<PmCompaniesScreen> createState() => _PmCompaniesScreenState();
}

class _PmCompaniesScreenState extends State<PmCompaniesScreen> {
  final _api = ApiClient.instance;
  bool _loading = true;
  String? _error;
  bool _canManage = false;
  List<PmType> _types = const [];
  List<PmCompany> _companies = const [];
  String? _filter;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await _api.get('/pm-companies') as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        _canManage = d['canManage'] == true;
        _types = [for (final t in d['types'] as List) PmType(t['id'].toString(), t['name'] as String)];
        _companies = [for (final c in d['companies'] as List) PmCompany.fromApi(c as Map<String, dynamic>)];
        if (!_types.any((t) => t.id == _filter)) _filter = null;
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'تعذّر تحميل الشركات: $e';
        _loading = false;
      });
    }
  }

  void _snack(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  int _count(String typeId) => _companies.where((c) => c.typeIds.contains(typeId)).length;

  @override
  Widget build(BuildContext context) {
    final shown = _filter == null ? _companies : _companies.where((c) => c.typeIds.contains(_filter)).toList();
    return Scaffold(
      appBar: ScreenTopBar(
        title: 'شركات الصيانة',
        actions: [
          if (_canManage)
            IconButton(icon: const Icon(Icons.category_outlined), tooltip: 'الأنواع', onPressed: _openTypes),
        ],
      ),
      floatingActionButton: _canManage
          ? FloatingActionButton.extended(
              backgroundColor: AppColors.maintenance,
              onPressed: () => _openForm(),
              icon: const Icon(Icons.add, color: Colors.white),
              label: const Text('شركة جديدة', style: TextStyle(color: Colors.white)),
            )
          : null,
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                    child: InfoNote(text: _error!, color: _danger, icon: Icons.error_outline),
                  ),
                if (_types.isNotEmpty)
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
                    child: Row(
                      children: [
                        _filterChip(null, 'الكل', _companies.length),
                        for (final t in _types) _filterChip(t.id, t.name, _count(t.id)),
                      ],
                    ),
                  ),
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: _load,
                    child: shown.isEmpty
                        ? ListView(
                            children: [
                              const SizedBox(height: 120),
                              Center(
                                child: Text(
                                  _error != null
                                      ? 'اسحب للأسفل للمحاولة مرة أخرى'
                                      : (_filter == null ? 'لا توجد شركات بعد' : 'لا توجد شركات من هذا النوع'),
                                  style: const TextStyle(color: AppColors.textMuted),
                                ),
                              ),
                            ],
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(20, 8, 20, 96),
                            itemCount: shown.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 10),
                            itemBuilder: (_, i) => _card(shown[i]),
                          ),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _filterChip(String? id, String label, int count) => Padding(
        padding: const EdgeInsetsDirectional.only(end: 8),
        child: ChoiceChip(
          label: Text('$label (${ArabicFormat.number(count)})'),
          selected: _filter == id,
          showCheckmark: false,
          selectedColor: AppColors.maintenance,
          backgroundColor: AppColors.surface,
          labelStyle: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: _filter == id ? Colors.white : AppColors.textSecondary,
          ),
          onSelected: (_) => setState(() => _filter = id),
        ),
      );

  Widget _visitPill(PmCompany c) {
    final d = c.daysLeft;
    if (d == null) return const StatusPill(label: 'بلا موعد', color: AppColors.textMuted, background: AppColors.divider);
    if (d < 0) return StatusPill(label: 'متأخرة ${_days(-d)}', color: _danger, background: const Color(0x1FB3261E));
    if (d == 0) return const StatusPill(label: 'اليوم', color: AppColors.warningText, background: AppColors.warningBg);
    final label = d == 1 ? 'غدًا' : 'بعد ${_days(d)}';
    return d <= 7
        ? StatusPill(label: label, color: AppColors.warningText, background: AppColors.warningBg)
        : StatusPill(label: label, color: AppColors.successText, background: AppColors.successBg);
  }

  Widget _card(PmCompany c) {
    const small = TextStyle(fontSize: 12.5, color: AppColors.textSecondary);
    final tight = TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8));
    final typeNames = [for (final t in _types) if (c.typeIds.contains(t.id)) t.name].join('، ');
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(c.name, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold))),
              const SizedBox(width: 8),
              _visitPill(c),
            ],
          ),
          const SizedBox(height: 4),
          Text(typeNames, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.maintenance)),
          if (c.nextVisit != null) ...[
            const SizedBox(height: 8),
            Text('موعد الزيارة: ${ArabicFormat.date(c.nextVisit!)}  •  ${_repeatLabel(c.repeatMonths)}', style: small),
          ],
          if (c.lastVisit != null) ...[
            const SizedBox(height: 4),
            Text('آخر زيارة: ${ArabicFormat.date(c.lastVisit!)}', style: small),
          ],
          if (c.contactName != null) ...[
            const SizedBox(height: 4),
            Text('المسؤول: ${c.contactName}', style: small),
          ],
          if (c.notes != null) ...[
            const SizedBox(height: 4),
            Text(c.notes!, style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted)),
          ],
          if (c.phone != null || c.visitsCount > 0 || _canManage) const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Wrap(
                  children: [
                    if (c.phone != null)
                      TextButton.icon(
                        style: tight,
                        onPressed: () => _call(c.phone!),
                        icon: const Icon(Icons.phone_outlined, size: 17),
                        label: Text(c.phone!, textDirection: TextDirection.ltr),
                      ),
                    if (_canManage)
                      TextButton.icon(
                        style: tight,
                        onPressed: () => _markVisited(c),
                        icon: const Icon(Icons.check_circle_outline, size: 17),
                        label: const Text('تمت الزيارة'),
                      ),
                    if (c.visitsCount > 0)
                      TextButton.icon(
                        style: tight,
                        onPressed: () => _openVisits(c),
                        icon: const Icon(Icons.history, size: 17),
                        label: Text('الزيارات السابقة (${ArabicFormat.number(c.visitsCount)})'),
                      ),
                  ],
                ),
              ),
              if (_canManage) ...[
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: 'تعديل',
                  icon: const Icon(Icons.edit_outlined, size: 19, color: AppColors.textMuted),
                  onPressed: () => _openForm(existing: c),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: 'حذف',
                  icon: const Icon(Icons.delete_outline, size: 19, color: _danger),
                  onPressed: () => _deleteCompany(c),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _call(String phone) async {
    final ok = await launchUrl(Uri(scheme: 'tel', path: phone.replaceAll(RegExp(r'[^\d+]'), ''))).catchError((_) => false);
    if (!ok && mounted) _snack('تعذّر فتح الاتصال');
  }

  Future<bool> _confirm(String title, String message, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('إلغاء')),
            TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(action, style: const TextStyle(color: _danger))),
          ],
        ),
      ) ??
      false;

  Future<void> _sheet(Widget child, {bool reload = true}) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => child,
    );
    if (reload) await _load();
  }

  Future<void> _markVisited(PmCompany c) => _sheet(_VisitForm(company: c));

  Future<void> _openVisits(PmCompany c) => _sheet(_VisitsSheet(company: c), reload: false);

  Future<void> _deleteCompany(PmCompany c) async {
    if (!await _confirm('حذف الشركة؟', 'ستختفي "${c.name}" وموعد زيارتها من القائمة.', 'حذف')) return;
    try {
      await _api.delete('/pm-companies/${c.id}');
    } catch (e) {
      if (mounted) _snack('تعذّر الحذف: $e');
    }
    await _load();
  }

  Future<void> _openForm({PmCompany? existing}) =>
      _sheet(_CompanyForm(types: _types, existing: existing, initialType: _filter));

  Future<void> _openTypes() => _sheet(_TypesSheet(types: _types));
}

class _Sheet extends StatelessWidget {
  final String title;
  final List<Widget> children;
  const _Sheet({required this.title, required this.children});

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: Container(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
          decoration: const BoxDecoration(
            color: AppColors.background,
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                const SizedBox(height: 16),
                ...children,
              ],
            ),
          ),
        ),
      );
}

class _CompanyForm extends StatefulWidget {
  final List<PmType> types;
  final PmCompany? existing;
  final String? initialType;
  const _CompanyForm({required this.types, this.existing, this.initialType});

  @override
  State<_CompanyForm> createState() => _CompanyFormState();
}

class _CompanyFormState extends State<_CompanyForm> {
  late final _name = TextEditingController(text: widget.existing?.name);
  late final _contact = TextEditingController(text: widget.existing?.contactName);
  late final _phone = TextEditingController(text: widget.existing?.phone);
  late final _notes = TextEditingController(text: widget.existing?.notes);
  late final Set<String> _typeIds = {
    ...?widget.existing?.typeIds,
    if (widget.existing == null && widget.initialType != null) widget.initialType!,
  };
  late DateTime? _visit = widget.existing?.nextVisit;
  late int? _repeat = widget.existing?.repeatMonths;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_name, _contact, _phone, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  Widget _label(String t) => Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 6),
        child: Text(t, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
      );

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final initial = _visit ?? now;
    final first = DateTime(now.year - 2);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(first) ? now : initial,
      firstDate: first,
      lastDate: DateTime(now.year + 10),
    );
    if (picked != null && mounted) setState(() => _visit = picked);
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    final body = {
      'name': _name.text.trim(),
      'contactName': _contact.text.trim(),
      'phone': _phone.text.trim(),
      'notes': _notes.text.trim(),
      'typeIds': _typeIds.toList(),
      'nextVisitDate': _visit == null ? null : _isoDay(_visit!),
      'repeatMonths': _visit == null ? null : _repeat,
    };
    try {
      final e = widget.existing;
      e == null
          ? await ApiClient.instance.post('/pm-companies', body)
          : await ApiClient.instance.patch('/pm-companies/${e.id}', body);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'تعذّر الحفظ: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ready = _name.text.trim().isNotEmpty && _typeIds.isNotEmpty;
    return _Sheet(
      title: widget.existing == null ? 'إضافة شركة صيانة' : 'تعديل الشركة',
      children: [
        const Text('اسم الشركة', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        TextField(controller: _name, decoration: fieldDecoration(), onChanged: (_) => setState(() {})),
        _label('النوع (تقدر تختار أكثر من نوع)'),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final t in widget.types)
              FilterChip(
                label: Text(t.name),
                selected: _typeIds.contains(t.id),
                selectedColor: AppColors.maintenance.withOpacity(0.15),
                backgroundColor: AppColors.surface,
                onSelected: (on) => setState(() => on ? _typeIds.add(t.id) : _typeIds.remove(t.id)),
              ),
          ],
        ),
        _label('موعد الزيارة القادمة'),
        InkWell(
          onTap: _pickDate,
          child: InputDecorator(
            decoration: fieldDecoration().copyWith(
              suffixIcon: _visit == null
                  ? const Icon(Icons.calendar_today_outlined, size: 18)
                  : IconButton(
                      icon: const Icon(Icons.close, size: 18),
                      tooltip: 'إزالة الموعد',
                      onPressed: () => setState(() => _visit = null),
                    ),
            ),
            child: Text(
              _visit == null ? 'اختر التاريخ' : ArabicFormat.date(_visit!),
              style: TextStyle(color: _visit == null ? AppColors.textMuted : AppColors.textPrimary),
            ),
          ),
        ),
        if (_visit != null) ...[
          _label('تتكرر الزيارة'),
          DropdownButtonFormField<int?>(
            initialValue: _repeat,
            decoration: fieldDecoration(),
            items: [
              for (final m in {..._repeatLabels.keys, _repeat}) DropdownMenuItem(value: m, child: Text(_repeatLabel(m))),
            ],
            onChanged: (v) => setState(() => _repeat = v),
          ),
        ],
        _label('اسم المسؤول (اختياري)'),
        TextField(controller: _contact, decoration: fieldDecoration()),
        _label('الجوال (اختياري)'),
        TextField(controller: _phone, keyboardType: TextInputType.phone, decoration: fieldDecoration()),
        _label('ملاحظات (اختياري)'),
        TextField(controller: _notes, minLines: 2, maxLines: 3, decoration: fieldDecoration()),
        if (_error != null) ...[
          const SizedBox(height: 10),
          InfoNote(text: _error!, color: _danger, icon: Icons.error_outline),
        ],
        const SizedBox(height: 18),
        _saving
            ? const Center(child: CircularProgressIndicator())
            : PrimaryButton(label: 'حفظ', color: AppColors.maintenance, onPressed: ready ? _save : null),
      ],
    );
  }
}

const int _kMaxPhotos = 10;

/// السيرفر يرفض طلبًا أكبر من ١٢ ميجابايت (lib/http/app.js)، فنوقفه هنا برسالة واضحة.
const int _kMaxUploadChars = 11 * 1024 * 1024;

/// شبكة صور مربعة، ثلاث في السطر.
class _PhotoGrid extends StatelessWidget {
  final List<Widget> children;
  const _PhotoGrid({required this.children});

  @override
  Widget build(BuildContext context) => GridView.count(
        crossAxisCount: 3,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        physics: const NeverScrollableScrollPhysics(),
        children: [for (final c in children) ClipRRect(borderRadius: BorderRadius.circular(12), child: c)],
      );
}


/// تسجيل زيارة: بيان العمل إجباري، وصور الفاتورة أو السند اختيارية (حتى ١٠).
class _VisitForm extends StatefulWidget {
  final PmCompany company;
  const _VisitForm({required this.company});

  @override
  State<_VisitForm> createState() => _VisitFormState();
}

class _VisitFormState extends State<_VisitForm> {
  final _work = TextEditingController();
  final List<({Uint8List bytes, String dataUrl})> _photos = [];
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _work.dispose();
    super.dispose();
  }

  Future<void> _pick(ImageSource source) async {
    try {
      final picker = ImagePicker();
      final List<XFile> picked;
      if (source == ImageSource.gallery) {
        picked = await picker.pickMultiImage(maxWidth: 1600, maxHeight: 1600, imageQuality: 75);
      } else {
        final one = await picker.pickImage(source: source, maxWidth: 1600, maxHeight: 1600, imageQuality: 75);
        picked = [if (one != null) one];
      }
      final room = _kMaxPhotos - _photos.length;
      final added = <({Uint8List bytes, String dataUrl})>[];
      for (final x in picked.take(room)) {
        final bytes = await x.readAsBytes();
        final name = x.name.toLowerCase();
        final ext = name.endsWith('.png') ? 'png' : name.endsWith('.webp') ? 'webp' : 'jpeg';
        added.add((bytes: bytes, dataUrl: 'data:image/$ext;base64,${base64Encode(bytes)}'));
      }
      if (!mounted) return;
      setState(() {
        _photos.addAll(added);
        _error = picked.length > room ? 'الحد الأقصى ١٠ صور، فأُضيفت أول ${ArabicFormat.number(room)} فقط' : null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = 'تعذّر إضافة الصورة: $e');
    }
  }

  Future<void> _save() async {
    if (_photos.fold<int>(0, (sum, p) => sum + p.dataUrl.length) > _kMaxUploadChars) {
      setState(() => _error = 'حجم الصور كبير، احذف صورة أو أكثر ثم احفظ');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final c = widget.company;
    try {
      await ApiClient.instance.post(
        '/pm-companies/${c.id}/visited',
        {
          'visitDate': c.nextVisit == null ? null : _isoDay(c.nextVisit!),
          'workDone': _work.text.trim(),
          'photos': [for (final p in _photos) p.dataUrl],
        },
        const Duration(seconds: 120),
      );
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'تعذّر الحفظ: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) => _Sheet(
        title: 'تمت الزيارة: ${widget.company.name}',
        children: [
          const Text('بيان العمل (إجباري)', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          TextField(
            controller: _work,
            minLines: 3,
            maxLines: 6,
            decoration: fieldDecoration(hint: 'اكتب ما عملته الشركة، مثال: تنظيف ٩ مكيفات وتغيير فلتر'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 14),
          Text(
            _photos.isEmpty
                ? 'صور الفاتورة أو السند (اختياري، حتى ١٠ صور)'
                : 'صور الفاتورة أو السند (${ArabicFormat.number(_photos.length)} من ١٠)',
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          if (_photos.isNotEmpty)
            _PhotoGrid(
              children: [
                for (final p in _photos)
                  Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.memory(p.bytes, fit: BoxFit.cover),
                      PositionedDirectional(
                        top: 4,
                        end: 4,
                        child: IconButton(
                          tooltip: 'إزالة الصورة',
                          style: IconButton.styleFrom(backgroundColor: Colors.black54, foregroundColor: Colors.white),
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.close, size: 16),
                          onPressed: _saving ? null : () => setState(() => _photos.remove(p)),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          if (_photos.length < _kMaxPhotos)
            Row(
              children: [
                TextButton.icon(
                  onPressed: _saving ? null : () => _pick(ImageSource.camera),
                  icon: const Icon(Icons.photo_camera_outlined, size: 18),
                  label: const Text('تصوير'),
                ),
                TextButton.icon(
                  onPressed: _saving ? null : () => _pick(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined, size: 18),
                  label: const Text('اختيار عدة صور من المعرض'),
                ),
              ],
            ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            InfoNote(text: _error!, color: _danger, icon: Icons.error_outline),
          ],
          const SizedBox(height: 18),
          _saving
              ? const Center(child: CircularProgressIndicator())
              : PrimaryButton(
                  label: 'حفظ الزيارة',
                  color: AppColors.maintenance,
                  onPressed: _work.text.trim().isEmpty ? null : _save,
                ),
        ],
      );
}

/// الزيارات السابقة لشركة: التاريخ وبيان العمل وصور الفواتير.
class _VisitsSheet extends StatefulWidget {
  final PmCompany company;
  const _VisitsSheet({required this.company});

  @override
  State<_VisitsSheet> createState() => _VisitsSheetState();
}

class _VisitsSheetState extends State<_VisitsSheet> {
  late final Future<dynamic> _visits = ApiClient.instance.get('/pm-companies/${widget.company.id}/visits');

  @override
  Widget build(BuildContext context) => FutureBuilder<dynamic>(
        future: _visits,
        builder: (context, snap) => _Sheet(
          title: 'زيارات ${widget.company.name}',
          children: [
            if (snap.hasError)
              InfoNote(text: 'تعذّر تحميل الزيارات: ${snap.error}', color: _danger, icon: Icons.error_outline)
            else if (!snap.hasData)
              const Center(child: CircularProgressIndicator())
            else
              for (final v in snap.data['visits'] as List) _visit(v as Map<String, dynamic>),
          ],
        ),
      );

  Widget _visit(Map<String, dynamic> v) => Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.surface,
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              [ArabicFormat.date(DateTime.parse(v['visit_date'] as String)), if (v['created_by'] != null) 'سجّلها ${v['created_by']}'].join('  •  '),
              style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
            const SizedBox(height: 6),
            Text(v['work_done'] as String, style: const TextStyle(fontSize: 14)),
            if ((v['photos'] as List? ?? const []).isNotEmpty) ...[
              const SizedBox(height: 10),
              _PhotoGrid(
                children: [
                  for (final url in [for (final p in v['photos'] as List) '$kApiOrigin$p'])
                    Semantics(
                      button: true,
                      label: 'فتح الصورة',
                      child: InkWell(
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => FullScreenPhotoViewer(url: url)),
                        ),
                        child: Image.network(
                          url,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const ColoredBox(
                            color: AppColors.divider,
                            child: Icon(Icons.broken_image_outlined, color: AppColors.textMuted),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      );
}

/// إدارة الأنواع: إضافة وتعديل الاسم وحذف. السيرفر يرفض حذف نوع عليه شركات.
class _TypesSheet extends StatefulWidget {
  final List<PmType> types;
  const _TypesSheet({required this.types});

  @override
  State<_TypesSheet> createState() => _TypesSheetState();
}

class _TypesSheetState extends State<_TypesSheet> {
  late final List<PmType> _types = [...widget.types];
  final _name = TextEditingController();
  PmType? _editing;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (e) {
      _error = '$e';
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _submit() => _run(() async {
        final e = _editing;
        final body = {'name': _name.text.trim()};
        final d = e == null
            ? await ApiClient.instance.post('/pm-companies/types', body)
            : await ApiClient.instance.patch('/pm-companies/types/${e.id}', body);
        final t = PmType(d['type']['id'].toString(), d['type']['name'] as String);
        e == null ? _types.add(t) : _types[_types.indexOf(e)] = t;
        _editing = null;
        _name.clear();
      });

  Future<void> _delete(PmType t) => _run(() async {
        await ApiClient.instance.delete('/pm-companies/types/${t.id}');
        _types.remove(t);
        if (_editing == t) {
          _editing = null;
          _name.clear();
        }
      });

  @override
  Widget build(BuildContext context) => _Sheet(
        title: 'أنواع الصيانة',
        children: [
          for (final t in _types)
            Row(
              children: [
                Expanded(child: Text(t.name, style: const TextStyle(fontSize: 14))),
                IconButton(
                  tooltip: 'تعديل',
                  icon: const Icon(Icons.edit_outlined, size: 19, color: AppColors.textMuted),
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                            _editing = t;
                            _name.text = t.name;
                          }),
                ),
                IconButton(
                  tooltip: 'حذف',
                  icon: const Icon(Icons.delete_outline, size: 19, color: _danger),
                  onPressed: _busy ? null : () => _delete(t),
                ),
              ],
            ),
          const SizedBox(height: 8),
          TextField(
            controller: _name,
            decoration: fieldDecoration(hint: _editing == null ? 'نوع جديد، مثال: مصاعد' : 'الاسم الجديد'),
            onChanged: (_) => setState(() {}),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            InfoNote(text: _error!, color: _danger, icon: Icons.error_outline),
          ],
          const SizedBox(height: 14),
          PrimaryButton(
            label: _editing == null ? 'إضافة النوع' : 'حفظ الاسم',
            color: AppColors.maintenance,
            onPressed: _busy || _name.text.trim().isEmpty ? null : _submit,
          ),
        ],
      );
}
