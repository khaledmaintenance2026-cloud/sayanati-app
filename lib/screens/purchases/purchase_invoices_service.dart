import '../../services/api_client.dart';
import '../../services/constants.dart';

/// فواتير الشراء (/api/purchase-invoices — routes/purchaseInvoices.js على السيرفر).
///
/// سير العمل (قرارات خالد 2026-12-14): القطعة تصل قبل الفاتورة، فالكمية تدخل المخزون عند
/// «تم التحقق ← نجحت» كالمعتاد. الفاتورة تُرفع لاحقًا (PDF أو صورة) لطلب واحد أو عدة طلبات،
/// يقرؤها الذكاء الاصطناعي إن كان مفعّلًا على السيرفر، ثم يراجعها مهند/أحمد/الإدارة بندًا بندًا
/// ويعتمدونها: يكتمل السعر ورقم القطعة وربط الصنف. الكرت الذي وصلت قطعته بلا فاتورة يظهر غامقًا.

double? _num(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.toDouble();
  return double.tryParse(v.toString());
}

String? _str(dynamic v) {
  if (v == null) return null;
  final s = v.toString().trim();
  return s.isEmpty ? null : s;
}

DateTime? _date(dynamic v) {
  final s = _str(v);
  if (s == null || s.length < 10) return null;
  return DateTime.tryParse(s.substring(0, 10));
}

List<Map<String, dynamic>> _maps(dynamic v) => (v is List) ? v.whereType<Map<String, dynamic>>().toList() : const [];

class InvoiceHeader {
  final String id;
  final String status; // analyzing | review | approved
  final String? supplierId;
  final String? supplierName;
  final String? supplierNameRaw;
  final String? invoiceNumber;
  final DateTime? invoiceDate;
  final String currency;
  final double? subtotal;
  final double? tax;
  final double? total;
  final String fileMime;
  final String fileUrl;
  final bool aiUsed;
  final String? aiError;
  final String? aiNotes;
  final String? notes;
  final String? totalMismatchReason;
  final String? uploadedBy;
  final String? approvedBy;
  final List<String> requestIds;

  InvoiceHeader.fromApi(Map<String, dynamic> d)
      : id = d['id'].toString(),
        status = _str(d['status']) ?? 'review',
        supplierId = _str(d['supplier_id']),
        supplierName = _str(d['supplier_name']),
        supplierNameRaw = _str(d['supplier_name_raw']),
        invoiceNumber = _str(d['invoice_number']),
        invoiceDate = _date(d['invoice_date']),
        currency = _str(d['currency']) ?? 'SAR',
        subtotal = _num(d['subtotal']),
        tax = _num(d['tax']),
        total = _num(d['total']),
        fileMime = _str(d['file_mime']) ?? '',
        fileUrl = _str(d['file_url']) ?? '/api/purchase-invoices/${d['id']}/file',
        aiUsed = d['ai_used'] == true,
        aiError = _str(d['ai_error']),
        aiNotes = _str(d['ai_notes']),
        notes = _str(d['notes']),
        totalMismatchReason = _str(d['total_mismatch_reason']),
        uploadedBy = _str(d['uploaded_by']),
        approvedBy = _str(d['approved_by']),
        requestIds = (d['request_ids'] is List) ? (d['request_ids'] as List).map((e) => e.toString()).toList() : const [];

  bool get isPdf => fileMime == 'application/pdf';
  bool get isApproved => status == 'approved';
  bool get isAnalyzing => status == 'analyzing';

  /// رابط فتح الملف في المتصفح: المسار محمي، فنمرّر رمز الدخول في ?token=.
  String fileLink() {
    final token = ApiClient.instance.token;
    final base = fileUrl.startsWith('http') ? fileUrl : '$kApiOrigin$fileUrl';
    return token == null ? base : '$base?token=${Uri.encodeQueryComponent(token)}';
  }
}

/// بند فاتورة قابل للتعديل في شاشة المراجعة.
class InvoiceLine {
  String description;
  String? partNo;
  double? quantity;
  String? unit;
  double? unitPrice;
  double? lineTotal;
  bool isPart;
  String? requestId;
  String? itemId;
  String? newItemName;
  final String? matchSource; // part_no | alias | request | ai | new
  final String? itemName;

  InvoiceLine({
    required this.description,
    this.partNo,
    this.quantity,
    this.unit,
    this.unitPrice,
    this.lineTotal,
    this.isPart = true,
    this.requestId,
    this.itemId,
    this.newItemName,
    this.matchSource,
    this.itemName,
  });

  factory InvoiceLine.fromApi(Map<String, dynamic> d) => InvoiceLine(
        description: _str(d['description']) ?? '',
        partNo: _str(d['part_no']),
        quantity: _num(d['quantity']),
        unit: _str(d['unit']),
        unitPrice: _num(d['unit_price']),
        lineTotal: _num(d['line_total']),
        isPart: d['is_part'] != false,
        requestId: _str(d['purchase_request_id']),
        itemId: _str(d['inventory_item_id']),
        newItemName: _str(d['new_item_name']),
        matchSource: _str(d['match_source']),
        itemName: _str(d['inventory_item_name']),
      );

  Map<String, dynamic> toApi() => {
        'description': description,
        'part_no': partNo,
        'quantity': quantity,
        'unit': unit,
        'unit_price': unitPrice,
        'line_total': lineTotal,
        'is_part': isPart,
        'purchase_request_id': requestId == null ? null : int.tryParse(requestId!),
        'inventory_item_id': itemId == null ? null : int.tryParse(itemId!),
        'new_item_name': itemId == null ? newItemName : null,
      };
}

class InvoiceRequestRef {
  final String id;
  final String title;
  final double quantity;
  final String unit;
  final String status;
  final double? cost;
  final bool sameSupplier;
  final String? supplierName;

  InvoiceRequestRef.fromApi(Map<String, dynamic> d)
      : id = d['id'].toString(),
        title = _str(d['title']) ?? '',
        quantity = _num(d['quantity']) ?? 1,
        unit = _str(d['unit']) ?? '',
        status = _str(d['status']) ?? '',
        cost = _num(d['cost']),
        sameSupplier = d['same_supplier'] == true,
        supplierName = _str(d['supplier_name']);
}

class InvoiceItemRef {
  final String id;
  final String name;
  final String? partNo;
  final String? unit;
  InvoiceItemRef.fromApi(Map<String, dynamic> d)
      : id = d['id'].toString(),
        name = _str(d['name']) ?? '',
        partNo = _str(d['part_no']),
        unit = _str(d['unit']);

  /// رقم القطعة داخل عزل اتجاه (LTR) حتى لا تنقلب الشرطات بجانب النص العربي.
  String get label => partNo == null ? name : '$name — \u2066$partNo\u2069';
}

class InvoiceWarning {
  final String code;
  final String message;
  InvoiceWarning.fromApi(Map<String, dynamic> d)
      : code = _str(d['code']) ?? '',
        message = _str(d['message']) ?? '';
}

class InvoiceDetail {
  final InvoiceHeader invoice;
  final List<InvoiceRequestRef> requests;
  final List<InvoiceLine> lines;
  final List<InvoiceWarning> warnings;
  final List<InvoiceRequestRef> candidates;
  final List<InvoiceItemRef> items;
  final List<(String, String)> suppliers;
  final bool ai;
  final Map<String, dynamic>? summary;

  InvoiceDetail.fromApi(Map<String, dynamic> d)
      : invoice = InvoiceHeader.fromApi(d['invoice'] as Map<String, dynamic>),
        requests = _maps(d['requests']).map(InvoiceRequestRef.fromApi).toList(),
        lines = _maps(d['lines']).map(InvoiceLine.fromApi).toList(),
        warnings = _maps(d['warnings']).map(InvoiceWarning.fromApi).toList(),
        candidates = _maps(d['candidates']).map(InvoiceRequestRef.fromApi).toList(),
        items = _maps(d['inventoryItems']).map(InvoiceItemRef.fromApi).toList(),
        suppliers = _maps(d['suppliers']).map((s) => (s['id'].toString(), _str(s['name']) ?? '')).toList(),
        ai = d['ai'] == true,
        summary = d['summary'] is Map<String, dynamic> ? d['summary'] as Map<String, dynamic> : null;
}

class PurchaseInvoicesService {
  PurchaseInvoicesService._();
  static final PurchaseInvoicesService instance = PurchaseInvoicesService._();
  static final ApiClient _api = ApiClient.instance;

  /// صلاحية رفع الفواتير ورؤية المبالغ (قسم المشتريات + الإدارة)، وهل القراءة الآلية مفعّلة.
  /// سيرفر بلا مسار الفواتير بعد → (false, false) بلا خطأ.
  Future<(bool canHandle, bool ai)> fetchMeta() async {
    try {
      final d = await _api.get('/purchase-invoices/meta') as Map<String, dynamic>;
      final p = (d['permissions'] as Map?) ?? const {};
      return (p['canHandle'] == true, d['ai'] == true);
    } catch (_) {
      return (false, false);
    }
  }

  /// حالة الفاتورة لكروت «وصلت» و«تم التحقق ← نجحت»: missing | review | approved.
  /// لا يرمي: سيرفر أقدم → خريطة فارغة (لا تلوين).
  Future<Map<String, String>> fetchBoardStatus() async {
    try {
      final d = await _api.get('/purchase-invoices/board-status');
      final s = (d is Map && d['statuses'] is Map) ? d['statuses'] as Map : const {};
      return s.map((k, v) => MapEntry(k.toString(), v.toString()));
    } catch (_) {
      return const {};
    }
  }

  Future<List<InvoiceHeader>> listForRequest(String requestId) async {
    final d = await _api.get('/purchase-invoices', query: {'request_id': requestId});
    return _maps(d).map(InvoiceHeader.fromApi).toList();
  }

  Future<InvoiceDetail> fetch(String id) async =>
      InvoiceDetail.fromApi(await _api.get('/purchase-invoices/$id') as Map<String, dynamic>);

  Future<InvoiceDetail> upload({required String fileDataUrl, required List<String> requestIds}) async {
    final d = await _api.post('/purchase-invoices', {
      'file': fileDataUrl,
      'request_ids': requestIds.map(int.parse).toList(),
    });
    return InvoiceDetail.fromApi(d as Map<String, dynamic>);
  }

  Future<InvoiceDetail> save(String id, Map<String, dynamic> body) async =>
      InvoiceDetail.fromApi(await _api.put('/purchase-invoices/$id', body) as Map<String, dynamic>);

  Future<InvoiceDetail> reanalyze(String id) async =>
      InvoiceDetail.fromApi(await _api.post('/purchase-invoices/$id/reanalyze') as Map<String, dynamic>);

  Future<InvoiceDetail> approve(String id) async =>
      InvoiceDetail.fromApi(await _api.post('/purchase-invoices/$id/approve') as Map<String, dynamic>);

  Future<void> remove(String id) async {
    await _api.delete('/purchase-invoices/$id');
  }
}
