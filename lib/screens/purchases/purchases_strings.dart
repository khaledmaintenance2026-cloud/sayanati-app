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
  // المكلّف بالشراء (طلب خالد 2026-12-24): مهند أو أحمد السراجي، اختياري.
  'assignee': ['المكلّف بالشراء', 'Assigned to'],
  'assignee_none_hint': ['بدون مكلّف: لا يصل الطلب لمهند حتى تكلّفه به', 'Unassigned: Mohanad will not see it until you assign it'],
  'unassigned': ['بدون مكلّف', 'Unassigned'],
  'assign': ['تكليف', 'Assign'],
  'assign_change': ['تغيير المكلّف', 'Change assignee'],
  'assign_title': ['من يشتري هذا الطلب؟', 'Who will buy this?'],
  'assign_done': ['تم التكليف', 'Assigned'],
  'ev_assigned': ['كُلّف', 'Assigned'],
  'equipment': ['المعدة', 'Equipment'],
  'item_kind': ['نوع الطلب', 'Request type'],
  'kind_consumable': ['عدة استهلاكية', 'Consumable'],
  'kind_machine_part': ['قطعة لمكينة', 'Machine part'],
  'machine': ['المكينة', 'Machine'],
  'machine_hint': ['اختر من القائمة أو اكتب اسم مكينة جديدة', 'Pick from the list or type a new machine'],
  'machine_new': ['مكينة جديدة: ستُضاف لقائمة المكائن', 'New machine: it will be added to the machines list'],
  'kind_required': ['اختر نوع الطلب', 'Choose the request type'],
  'machine_required': ['اكتب اسم المكينة', 'Enter the machine name'],
  'ev_machine_added': ['أُضيفت مكينة جديدة لقائمة المكائن', 'New machine added to the machines list'],
  'inventory_item': ['صنف المخزون المرتبط', 'Linked inventory item'],
  'needed_by': ['تاريخ الحاجة', 'Needed by'],
  'cost': ['المبلغ (ريال)', 'Amount (SAR)'],
  'cost_invalid': ['اكتب المبلغ أرقامًا فقط، مثل 115.50', 'Enter the amount as a number, e.g. 115.50'],
  'title_required': ['اكتب اسم القطعة', 'Enter the part name'],
  'desc_required': ['اكتب الوصف', 'Enter the description'],
  'qty_invalid': ['اكتب كمية صحيحة', 'Enter a valid quantity'],
  'supplier_required': ['اكتب اسم المورّد', 'Enter the supplier'],
  'supplier_new': ['مورّد جديد، يُضاف للقائمة عند الحفظ', 'New supplier, added on save'],
  'stays_arrived': ['والطلب في «وصلت القطعة لورشة الصيانة»', 'and the request is in “Arrived at maintenance”'],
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
  'ev_received': ['استُلمت في المخزون', 'Received in stock'],
  'stock_added': ['دخلت المخزون', 'Added to stock'],
  'ev_moved_back': ['أُرجع', 'Moved back'],
  'ev_reopened': ['أُعيد الطلب', 'Requested again'],
  'ev_edited': ['عُدّل', 'Edited'],
  'ev_deleted': ['حُذف', 'Deleted'],
  // اعتماد الطلب قبل طلب القطعة (طلب خالد 2026-12-17): عبدالإله هائل أو محمد صلاح.
  'col_pending': ['بانتظار الاعتماد', 'Awaiting approval'],
  'awaiting_approval': ['بانتظار اعتماد عبدالإله أو محمد', 'Awaiting approval'],
  'pr_approve': ['اعتماد', 'Approve'],
  'pr_reject': ['رفض', 'Reject'],
  'pr_approved_by': ['اعتمده', 'Approved by'],
  'pr_approve_confirm': ['اعتماد هذا الطلب؟ بعدها يقدر قسم المشتريات يطلب القطعة.', 'Approve this request? Purchasing can then order it.'],
  'pr_approve_note': ['ملاحظة (اختياري)', 'Note (optional)'],
  'pr_reject_reason': ['سبب الرفض', 'Reason for rejecting'],
  'pr_reject_confirm': ['رفض الطلب يحذفه من اللوحة ويبلغ رافعه.', 'Rejecting removes the request from the board and notifies the requester.'],
  'pr_approved_ok': ['تم اعتماد الطلب', 'Request approved'],
  'pr_rejected_ok': ['تم رفض الطلب', 'Request rejected'],
  'needs_approval_first': ['الطلب بانتظار الاعتماد: لا يُطلب قبل اعتماد عبدالإله أو محمد', 'This request needs approval before it can be ordered'],
  'ev_approved': ['اعتُمد الطلب', 'Approved'],
  'ev_approval_rejected': ['رُفض الطلب', 'Rejected'],
  'saved': ['تم الحفظ', 'Saved'],
  'created_ok': ['أُرسل طلب المشتريات', 'Purchase request submitted'],
  'drag_hint': ['اسحب الكرت لنقله بين الأعمدة', 'Drag a card to move it between columns'],
  'drag_hint_touch': ['اضغط مطوّلًا على الكرت ثم اسحبه', 'Long-press a card, then drag it'],
  // فواتير الشراء (2026-12-14)
  'invoice_missing': ['بانتظار الفاتورة', 'Awaiting invoice'],
  'invoice_review': ['الفاتورة بانتظار الاعتماد', 'Invoice pending approval'],
  'invoice_approved': ['الفاتورة معتمدة', 'Invoice approved'],
  'invoice_analyzing': ['تُقرأ الفاتورة…', 'Reading invoice…'],
  'invoices': ['الفواتير', 'Invoices'],
  'invoice_requests': ['الطلبات في هذه الفاتورة', 'Requests on this invoice'],
  'no_invoices': ['لم تُرفع فاتورة لهذا الطلب بعد', 'No invoice uploaded for this request yet'],
  'invoice_attach_here': ['إرفاق الفاتورة (صورة أو PDF)', 'Attach invoice (image or PDF)'],
  'invoice_attached_pdf': ['فاتورة PDF', 'PDF invoice'],
  'invoice_attached_image': ['صورة الفاتورة', 'Invoice photo'],
  'invoice_remove': ['إزالة الفاتورة', 'Remove invoice'],
  'invoice_uploaded_ok': ['رُفعت الفاتورة', 'Invoice uploaded'],
  'invoice_upload_failed': ['انتقل الطلب، لكن الفاتورة لم تُرفع. أرفقها من تفاصيل الطلب', 'Request moved, but the invoice was not uploaded. Attach it from the request details'],
  'attach_invoice': ['إرفاق فاتورة', 'Attach invoice'],
  'invoice_pdf': ['ملف PDF', 'PDF file'],
  'invoice_photo_camera': ['تصوير الفاتورة', 'Photograph the invoice'],
  'invoice_photo_gallery': ['صورة من المعرض', 'Image from gallery'],
  'invoice_other_requests': ['طلبات أخرى في نفس الفاتورة', 'Other requests on the same invoice'],
  'invoice_other_hint': ['اختر الطلبات الأخرى التي تغطيها هذه الفاتورة (نفس المورّد أولًا)', 'Pick other requests this invoice covers (same supplier first)'],
  'same_supplier': ['نفس المورّد', 'Same supplier'],
  'upload': ['رفع', 'Upload'],
  'uploading': ['جارٍ الرفع…', 'Uploading…'],
  'file_too_big': ['الملف أكبر من ٨ ميجا', 'File is larger than 8 MB'],
  'invoice': ['فاتورة', 'Invoice'],
  'invoice_review_title': ['مراجعة الفاتورة', 'Review invoice'],
  'open_file': ['فتح الملف', 'Open file'],
  'invoice_number': ['رقم الفاتورة', 'Invoice number'],
  'invoice_date': ['تاريخ الفاتورة', 'Invoice date'],
  'subtotal': ['المجموع قبل الضريبة', 'Subtotal'],
  'tax': ['الضريبة', 'VAT'],
  'total': ['الإجمالي', 'Total'],
  'lines': ['البنود', 'Lines'],
  'add_line': ['إضافة بند', 'Add line'],
  'line_desc': ['الوصف في الفاتورة', 'Description on invoice'],
  'part_no': ['رقم القطعة', 'Part number'],
  'unit_price': ['سعر الوحدة', 'Unit price'],
  'line_total': ['المبلغ', 'Amount'],
  'line_request': ['الطلب', 'Request'],
  'no_request_extra': ['بلا طلب (قطعة إضافية)', 'No request (extra part)'],
  'line_item': ['صنف المخزون', 'Inventory item'],
  'new_item': ['صنف جديد', 'New item'],
  'new_item_name': ['اسم الصنف الجديد', 'New item name'],
  'is_part': ['قطعة تدخل المخزون', 'Part (goes to inventory)'],
  'not_part_hint': ['شحن أو خدمة أو رسوم: لا يدخل المخزون', 'Shipping, service or fee: not stocked'],
  'match_part_no': ['طابق رقم القطعة', 'Matched by part number'],
  'match_alias': ['اعتُمد سابقًا لنفس المورّد', 'Approved before for this supplier'],
  'match_request': ['صنف الطلب', 'Request item'],
  'match_ai': ['اقتراح الذكاء الاصطناعي', 'AI suggestion'],
  'match_new': ['لم يُعرف: صنف جديد', 'Unknown: new item'],
  'warnings': ['تنبيهات', 'Warnings'],
  'mismatch_reason': ['سبب اختلاف الإجمالي', 'Reason totals differ'],
  'mismatch_reason_hint': ['مطلوب عند الاعتماد إذا اختلف مجموع البنود عن إجمالي الفاتورة', 'Required to approve when line sum differs from invoice total'],
  'notes': ['ملاحظات', 'Notes'],
  'reanalyze': ['أعد القراءة', 'Read again'],
  'reanalyze_confirm': ['ستُستبدل البنود الحالية بقراءة جديدة للملف. متابعة؟', 'Current lines will be replaced by a new reading. Continue?'],
  'approve': ['اعتماد الفاتورة', 'Approve invoice'],
  'approve_confirm': ['بعد الاعتماد يُحدَّث المخزون (السعر ورقم القطعة والربط) ولا تُعدَّل الفاتورة. متابعة؟', 'After approval inventory is updated (price, part no, links) and the invoice is locked. Continue?'],
  'approved_ok': ['اعتُمدت الفاتورة', 'Invoice approved'],
  'approved_summary': ['دخل المخزون {s} بند، أُنشئ {c} صنف، رُبط {l} طلب، اكتملت تكلفة {f} طلب', 'Stocked {s}, new items {c}, linked {l}, costs filled {f}'],
  'delete_invoice_confirm': ['حذف هذه الفاتورة قبل اعتمادها؟', 'Delete this invoice before approval?'],
  'ai_off': ['القراءة الآلية غير مفعّلة على السيرفر: أدخل البنود يدويًا', 'Automatic reading is off on the server: enter lines manually'],
  'ai_read_done': ['قرأها الذكاء الاصطناعي: راجع كل بند قبل الاعتماد', 'Read by AI: check every line before approving'],
  'analyzing_wait': ['يقرأ الذكاء الاصطناعي الفاتورة الآن، تصلك رسالة عند الانتهاء', 'AI is reading the invoice; you will be notified when done'],
  'uploaded_by': ['رفعها', 'Uploaded by'],
  'approved_by': ['اعتمدها', 'Approved by'],
  'unsaved': ['تعديلات غير محفوظة', 'Unsaved changes'],
  'ev_invoice_uploaded': ['رُفعت فاتورة', 'Invoice uploaded'],
  'ev_invoice_approved': ['اعتُمدت الفاتورة', 'Invoice approved'],
};

/// نص الواجهة باللغة المختارة.
String tr(String key) {
  final v = _t[key];
  if (v == null) return key;
  return PurchasesLang.isEn ? v[1] : v[0];
}

String statusLabel(String status) => tr('col_$status');

String delayedLabel(int days) => tr('delayed_days').replaceAll('{n}', pNum(days));
