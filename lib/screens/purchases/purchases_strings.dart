import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/arabic_format.dart';

/// لغة قسم «المشتريات» فقط (عربي / English) — طلب 2026-12-13: يفضَّل أن يعمل القسم
/// باللغتين (أحمد السراجي يستخدم الإنجليزي). باقي التطبيق عربي كما هو. الاختيار يُحفظ
/// على الجهاز لكل مستخدم.
class PurchasesLang {
  PurchasesLang._();

  static const _prefKey = 'purchases_lang';
  static final ValueNotifier<String> code = ValueNotifier<String>('ar');
  static bool _loaded = false;

  static bool get isEn => code.value == 'en';
  static TextDirection get direction => isEn ? TextDirection.ltr : TextDirection.rtl;

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final v = prefs.getString(_prefKey);
      if (v == 'en' || v == 'ar') code.value = v!;
    } catch (_) {}
  }

  static Future<void> toggle() async {
    code.value = isEn ? 'ar' : 'en';
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefKey, code.value);
    } catch (_) {}
  }
}

/// أرقام العرض: هندية (٠١٢) في الواجهة العربية، ولاتينية في الإنجليزية.
String pNum(Object v) => PurchasesLang.isEn ? v.toString() : ArabicFormat.toEasternDigits(v);

String pDate(DateTime d) {
  final y = d.year.toString().padLeft(4, '0');
  final m = d.month.toString().padLeft(2, '0');
  final day = d.day.toString().padLeft(2, '0');
  return PurchasesLang.isEn ? '$day/$m/$y' : ArabicFormat.toEasternDigits('$y/$m/$day');
}

String pDateTime(DateTime d) {
  final h = d.hour.toString().padLeft(2, '0');
  final min = d.minute.toString().padLeft(2, '0');
  return '${pDate(d)} ${pNum('$h:$min')}';
}

String pQty(double q) => pNum(q == q.roundToDouble() ? q.toInt().toString() : q.toStringAsFixed(2));

String pMoney(double v) => '${pNum(v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2))} ${tr('sar')}';

const Map<String, List<String>> _t = {
  // [عربي, English]
  'purchases': ['المشتريات', 'Purchases'],
  'col_requested': ['مشتريات مطلوبة', 'Requested'],
  'col_ordered': ['تم طلب القطعة في ورشة التصنيع', 'Ordered at workshop'],
  'col_arrived': ['وصلت القطعة لورشة الصيانة', 'Arrived at maintenance'],
  'col_verified': ['تم التحقق', 'Verified'],
  'passed': ['نجحت', 'Passed'],
  'rejected': ['مرفوضة', 'Rejected'],
  'urgent': ['عاجل', 'Urgent'],
  'normal': ['عادي', 'Normal'],
  'overdue': ['تجاوز موعد الوصول', 'Past expected date'],
  'delayed_days': ['متأخر {n} أيام', 'Delayed {n} days'],
  'empty_column': ['لا توجد طلبات', 'No requests'],
  'new_purchase': ['مهمة مشتريات', 'Purchase task'],
  'new_maintenance_task': ['مهمة صيانة', 'Maintenance task'],
  'edit_purchase': ['تعديل طلب المشتريات', 'Edit purchase request'],
  'part_name': ['اسم القطعة', 'Part name'],
  'description': ['الوصف', 'Description'],
  'description_hint': ['المواصفات وسبب الطلب', 'Specs and reason'],
  'photos': ['الصور', 'Photos'],
  'add_photo': ['إضافة صورة', 'Add photo'],
  'camera': ['التقاط صورة بالكاميرا', 'Take a photo'],
  'gallery': ['اختيار من المعرض', 'Choose from gallery'],
  'status': ['الحالة', 'Status'],
  'quantity': ['الكمية', 'Quantity'],
  'unit': ['الوحدة', 'Unit'],
  'unit_default': ['قطعة', 'pc'],
  'priority': ['الأولوية', 'Priority'],
  'work_order': ['أمر العمل المرتبط', 'Linked work order'],
  'none': ['بدون', 'None'],
  'equipment': ['المعدة', 'Equipment'],
  'inventory_item': ['صنف المخزون المرتبط', 'Linked inventory item'],
  'needed_by': ['تاريخ الحاجة', 'Needed by'],
  'cost': ['التكلفة (ريال)', 'Cost (SAR)'],
  'sar': ['ريال', 'SAR'],
  'supplier': ['المورّد (ورشة التصنيع)', 'Supplier (workshop)'],
  'new_supplier': ['مورّد جديد', 'New supplier'],
  'supplier_name': ['اسم المورّد', 'Supplier name'],
  'po_number': ['رقم أمر الشراء / عرض السعر', 'PO / quote number'],
  'expected_arrival': ['تاريخ الوصول المتوقع', 'Expected arrival'],
  'optional': ['اختياري', 'optional'],
  'save': ['حفظ', 'Save'],
  'send': ['إرسال الطلب', 'Submit request'],
  'cancel': ['إلغاء', 'Cancel'],
  'confirm': ['تأكيد', 'Confirm'],
  'required': ['مطلوب', 'Required'],
  'photo_required': ['أرفق صورة واحدة على الأقل', 'Attach at least one photo'],
  'max_photos': ['الحد الأقصى ٣ صور', 'Up to 3 photos'],
  'move_to': ['نقل إلى…', 'Move to…'],
  'reason_back': ['سبب الرجوع', 'Reason for moving back'],
  'verify_title': ['نتيجة التحقق', 'Verification result'],
  'verify_question': ['هل نجحت القطعة في العمل؟', 'Did the part work?'],
  'result_notes': ['ملاحظة الفحص', 'Inspection note'],
  'add_to_inventory': ['أضف الكمية للمخزون', 'Add quantity to inventory'],
  'order_title': ['طلب القطعة من المورّد', 'Order from supplier'],
  'reopen': ['إعادة الطلب', 'Request again'],
  'details': ['تفاصيل الطلب', 'Request details'],
  'history': ['السجل', 'History'],
  'requested_by': ['رفعه', 'Requested by'],
  'delete': ['حذف', 'Delete'],
  'delete_confirm': ['حذف هذا الطلب من اللوحة؟ يبقى محفوظًا في السجل.', 'Remove this request from the board? It stays in the records.'],
  'edit': ['تعديل', 'Edit'],
  'search': ['بحث', 'Search'],
  'all': ['الكل', 'All'],
  'refresh': ['تحديث', 'Refresh'],
  'language': ['English', 'عربي'],
  'conflict': ['تغيّرت حالة الطلب من مستخدم آخر، تم تحديث اللوحة', 'Someone else moved this card; the board was refreshed'],
  'read_only': ['للاطلاع فقط', 'View only'],
  'ev_created': ['أُنشئ الطلب', 'Created'],
  'ev_moved': ['نُقل', 'Moved'],
  'ev_moved_back': ['أُرجع', 'Moved back'],
  'ev_reopened': ['أُعيد الطلب', 'Requested again'],
  'ev_edited': ['عُدّل', 'Edited'],
  'ev_deleted': ['حُذف', 'Deleted'],
  'saved': ['تم الحفظ', 'Saved'],
  'created_ok': ['أُرسل طلب المشتريات', 'Purchase request submitted'],
  'drag_hint': ['اسحب الكرت لنقله بين الأعمدة', 'Drag a card to move it between columns'],
  'drag_hint_touch': ['اضغط مطوّلًا على الكرت ثم اسحبه', 'Long-press a card, then drag it'],
};

/// نص الواجهة باللغة المختارة.
String tr(String key) {
  final v = _t[key];
  if (v == null) return key;
  return PurchasesLang.isEn ? v[1] : v[0];
}

String statusLabel(String status) => tr('col_$status');

String delayedLabel(int days) => tr('delayed_days').replaceAll('{n}', pNum(days));
