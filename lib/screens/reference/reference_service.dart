import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../services/api_client.dart';

/// عنوان خادم «مرجع الصيانة» (مستقل عن سيرفر صيانتي، ويتحقق من نفس رمز الدخول).
const String kReferenceBaseUrl = String.fromEnvironment('REFERENCE_BASE', defaultValue: 'https://ref.almas2.com');

typedef RefRow = Map<String, dynamic>;

class ReferenceException implements Exception {
  final String message;
  ReferenceException(this.message);
  @override
  String toString() => message;
}

class ReferenceData {
  final List<RefRow> machines;
  final List<RefRow> parts;
  final List<RefRow> guides;
  final List<RefRow> docs;
  /// خادم المرجع يدعم المساعد (لا يظهر زره قبل تحديث الخادم).
  final bool ai;
  ReferenceData(this.machines, this.parts, this.guides, this.docs, {this.ai = false});
}

/// الوصول محصور بقائمة الأسماء التي يحددها المدير/مسؤول الصيانة في المرجع. إخفاء التبويب هنا
/// للعرض فقط؛ القيد الملزم على خادم المرجع نفسه (يرفض البيانات والملفات لغير المضافين).
class ReferenceService {
  ReferenceService._();
  static final ReferenceService instance = ReferenceService._();

  /// مستوى المستخدم الحالي: read أو edit أو manage، وnull = لا يرى التبويب.
  final ValueNotifier<String?> level = ValueNotifier<String?>(null);

  String? _checkedToken;
  DateTime _checkedAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _checking = false;
  String _ticket = '';
  DateTime _ticketUntil = DateTime.fromMillisecondsSinceEpoch(0);

  Map<String, String> get _headers => {'Authorization': 'Bearer ${ApiClient.instance.token ?? ''}'};

  /// يسأل الخادم مرة لكل رمز دخول، ويعيد السؤال كل 5 دقائق. لا يرمي أي استثناء.
  Future<void> ensureAccess() async {
    final token = ApiClient.instance.token;
    if (token == null) {
      _checkedToken = null;
      level.value = null;
      return;
    }
    final same = token == _checkedToken;
    if (_checking || (same && DateTime.now().difference(_checkedAt).inMinutes < 5)) return;
    _checking = true;
    if (!same) level.value = null; // حساب آخر: لا يظهر التبويب قبل التحقق
    try {
      final res = await http.get(Uri.parse('$kReferenceBaseUrl/api/me'), headers: _headers).timeout(const Duration(seconds: 12));
      if (token != ApiClient.instance.token) return;
      if (res.statusCode == 200) {
        final data = jsonDecode(utf8.decode(res.bodyBytes));
        level.value = data is Map && data['user'] != null ? data['level'] as String? : null;
        _checkedToken = token;
        _checkedAt = DateTime.now();
      }
    } catch (_) {
      // لا اتصال بالمرجع: نبقي الحالة السابقة لنفس الحساب، ونحاول لاحقًا.
    } finally {
      _checking = false;
    }
  }

  Future<ReferenceData> load() async {
    final token = ApiClient.instance.token;
    http.Response res;
    try {
      res = await http.get(Uri.parse('$kReferenceBaseUrl/api/data'), headers: _headers).timeout(const Duration(seconds: 25));
    } catch (_) {
      throw ReferenceException('تعذّر الاتصال بمرجع الصيانة، تحقق من الشبكة ثم أعد المحاولة.');
    }
    if (res.statusCode == 401 || res.statusCode == 403) {
      if (token == ApiClient.instance.token) level.value = null;
      throw ReferenceException('حسابك غير مضاف إلى فريق المرجع. اطلب من مسؤول الصيانة إضافتك.');
    }
    if (res.statusCode != 200) throw ReferenceException('خادم المرجع لا يستجيب (${res.statusCode}).');
    final d = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    final t = d['ticket'];
    if (t is Map) {
      _ticket = '${t['value']}';
      // هامش دقيقتين قبل انتهاء صلاحية روابط الملفات.
      _ticketUntil = DateTime.now().add(Duration(milliseconds: (t['ms'] as num).toInt()) - const Duration(minutes: 2));
    }
    List<RefRow> rows(String k) => ((d[k] as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    return ReferenceData(rows('machines'), rows('parts'), rows('guides'), rows('docs'), ai: d['ai'] == true);
  }

  bool get ticketFresh => DateTime.now().isBefore(_ticketUntil);

  String fileUrl(String file) => '$kReferenceBaseUrl/files/$file?t=$_ticket';
}

// ---------- لغة العرض والنص المختلط ----------

/// لغة عرض المرجع: ar أو en (زر أعلى الشاشة)، وتبقى ما دام التطبيق مفتوحًا.
final ValueNotifier<String> refLang = ValueNotifier<String>('ar');

String tr(String ar, String en) => refLang.value == 'ar' ? ar : en;

final RegExp _arabic = RegExp(r'[\u0600-\u06FF]');
final RegExp _latin = RegExp(
    r'[±≤≥~+−-]?[A-Za-z0-9](?:[A-Za-z0-9:/.,+±%Ω°²³×~=_&–−-]*[A-Za-z0-9%Ω²³+−-])?(?:\.? (?:[+×/–-] )?(?=[A-Za-z0-9±])[±]?[A-Za-z0-9](?:[A-Za-z0-9:/.,+±%Ω°²³×~=_&–−-]*[A-Za-z0-9%Ω²³+−-])?)*');

bool hasArabic(String s) => _arabic.hasMatch(s);

/// يحفظ ترتيب المصطلحات والأرقام الإنجليزية داخل السطر العربي (مثل 0.6-0.8 MPa).
String iso(String s) {
  if (!hasArabic(s)) return s;
  return s.split('\n').map((l) => l.replaceAllMapped(_latin, (m) => '\u2066${m[0]}\u2069')).join('\n');
}

/// النص باللغة المختارة كما هو، وإن لم يوجد فباللغة الأخرى.
String pickRaw(RefRow r, String field) {
  final other = refLang.value == 'ar' ? 'en' : 'ar';
  final a = '${r['${field}_${refLang.value}'] ?? ''}';
  return a.isNotEmpty ? a : '${r['${field}_$other'] ?? ''}';
}

String pick(RefRow r, String field) => iso(pickRaw(r, field));

final _enRun = RegExp(r"[A-Za-z0-9][A-Za-z0-9 .:/+\-_#°%Ω²³'=]*[A-Za-z0-9°%Ω²³]|[A-Za-z]");
final _kept = RegExp(r'\([^)]*\)|\[[^\]]*\]|«[^»]*»');
final _listMark = RegExp(r'^(\s*(?:[\d٠-٩]+[.)\-]|[-•*])\s+)');

/// في التعليمات العربية يوضع كل مصطلح هندسي إنجليزي بين قوسين: افصل (Main Switch).
/// ما هو داخل () أو [] أو «» يبقى كما هو، وكذلك أرقام البنود والأرقام وحدها.
/// يُطبَّق على كل أسطر النص إذا كان النص عربيًا، حتى السطر المكتوب كله بالإنجليزي.
String parenEn(String text, {bool? ar}) => !(ar ?? hasArabic(text)) ? text : text.split('\n').map((line) {
      final mark = _listMark.firstMatch(line)?.group(1) ?? '';
      final body = line.substring(mark.length);
      final out = StringBuffer(mark);
      var at = 0;
      String wrap(String s) => s.replaceAllMapped(_enRun, (m) => RegExp('[A-Za-z]').hasMatch(m[0]!) ? '(${m[0]})' : m[0]!);
      for (final k in _kept.allMatches(body)) {
        out.write(wrap(body.substring(at, k.start)));
        out.write(k[0]);
        at = k.end;
      }
      out.write(wrap(body.substring(at)));
      return out.toString();
    }).join('\n');

/// توحيد الحروف العربية للبحث: أ/إ/آ، ة/ه، ى/ي، والتشكيل والأرقام العربية.
String normalize(String s) => s
    .toLowerCase()
    .replaceAll(RegExp(r'[\u064B-\u0652ـ\u2066\u2069]'), '')
    .replaceAll(RegExp(r'[أإآ]'), 'ا')
    .replaceAll('ة', 'ه')
    .replaceAll('ى', 'ي')
    .replaceAllMapped(RegExp(r'[٠-٩]'), (m) => '${'٠١٢٣٤٥٦٧٨٩'.indexOf(m[0]!)}');

const Set<String> _notSearchable = {'id', 'machine_id', 'photo', 'file', 'dept', 'kind', 'lang', 'size', 'category', 'cover', 'photo_kind', 'photo_src', 'link'};

bool matches(RefRow r, List<String> words) {
  if (words.isEmpty) return true;
  final text = normalize(r.entries.where((e) => !_notSearchable.contains(e.key)).map((e) => '${e.value ?? ''}').join(' '));
  return words.every(text.contains);
}

List<String> searchWords(String q) => normalize(q).split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();

const List<String> kRefCategories = ['mixing', 'filling', 'wrapping', 'coding', 'conveying', 'measuring', 'utilities', 'workshop', ''];

String categoryLabel(String c) {
  switch (c) {
    case 'mixing':
      return tr('التحضير والخلط', 'Mixing');
    case 'filling':
      return tr('التعبئة والكبس', 'Filling and crimping');
    case 'wrapping':
      return tr('التغليف', 'Wrapping');
    case 'coding':
      return tr('الترميز والطباعة', 'Coding and printing');
    case 'conveying':
      return tr('السيور والنقل', 'Conveying');
    case 'measuring':
      return tr('الوزن والقياس', 'Weighing and measuring');
    case 'utilities':
      return tr('المرافق', 'Utilities');
    case 'workshop':
      return tr('معدات الورشة', 'Workshop equipment');
    default:
      return tr('غير مصنف', 'Uncategorized');
  }
}

const List<String> kDocKinds = ['manual', 'diagram', 'parts', 'adjust', 'cert', ''];

String docKindOf(RefRow d) {
  final k = '${d['kind'] ?? ''}';
  return kDocKinds.contains(k) ? k : '';
}

String docKindLabel(String k) {
  switch (k) {
    case 'manual':
      return tr('أدلة التشغيل والصيانة', 'Manuals');
    case 'diagram':
      return tr('المخططات والرسومات', 'Diagrams and drawings');
    case 'parts':
      return tr('قوائم قطع الغيار', 'Spare parts lists');
    case 'adjust':
      return tr('الضبط والمعايرة', 'Adjustment and calibration');
    case 'cert':
      return tr('الشهادات والبرامج', 'Certificates and software');
    default:
      return tr('ملفات أخرى', 'Other files');
  }
}

String kindLabel(String k) {
  switch (k) {
    case 'operation':
      return tr('طريقة الاستخدام', 'Operation');
    case 'maintenance':
      return tr('صيانة', 'Maintenance');
    case 'fault':
      return tr('أعطال وحلول', 'Troubleshooting');
    default:
      return tr('سلامة', 'Safety');
  }
}

String deptLabel(String d) => d == 'elec' ? tr('الكهرباء', 'Electrical') : tr('الميكانيكا', 'Mechanical');
bool inDept(RefRow r, String dept) => r['dept'] == dept || r['dept'] == 'both';
