import 'custody.dart';
import 'inventory.dart';

/// سند صرف: عدة أصناف لشخص واحد دفعة واحدة (راجع routes/stockIssues.js على السيرفر).
class StockIssue {
  final String id;
  final String recipientName;
  final String issuedBy;
  final DateTime createdAt;
  final String? workOrderId;
  final String? workOrderDescription;
  final String? notes;
  final List<StockIssueLine> lines;

  const StockIssue({
    required this.id,
    required this.recipientName,
    required this.issuedBy,
    required this.createdAt,
    this.workOrderId,
    this.workOrderDescription,
    this.notes,
    required this.lines,
  });

  factory StockIssue.fromApi(Map<String, dynamic> d) => StockIssue(
        id: d['id'].toString(),
        recipientName: (d['recipient_name'] as String?) ?? '',
        issuedBy: (d['issued_by'] as String?) ?? '',
        createdAt: DateTime.tryParse(d['created_at']?.toString() ?? '')?.toLocal() ?? DateTime.now(),
        workOrderId: d['work_order_id']?.toString(),
        workOrderDescription: d['work_order_description'] as String?,
        notes: d['notes'] as String?,
        lines: ((d['lines'] as List?) ?? const []).whereType<Map<String, dynamic>>().map(StockIssueLine.fromApi).toList(),
      );
}

class StockIssueLine {
  final String id;
  final String kind; // stock | custody | request
  final String itemName;
  final String? unit;
  final int quantity;
  final int returnedQuantity;
  final bool returned;
  final String? workOrderId;
  final DateTime? expectedReturnAt;

  const StockIssueLine({
    required this.id,
    required this.kind,
    required this.itemName,
    this.unit,
    required this.quantity,
    this.returnedQuantity = 0,
    this.returned = false,
    this.workOrderId,
    this.expectedReturnAt,
  });

  bool get isCustody => kind == 'custody';
  int get left => quantity - returnedQuantity;

  factory StockIssueLine.fromApi(Map<String, dynamic> d) => StockIssueLine(
        id: d['id'].toString(),
        kind: (d['kind'] as String?) ?? 'stock',
        itemName: (d['item_name'] as String?) ?? '',
        unit: d['unit'] as String?,
        quantity: (d['quantity'] as num?)?.round() ?? 1,
        returnedQuantity: (d['returned_quantity'] as num?)?.round() ?? 0,
        returned: d['returned'] == true,
        workOrderId: d['work_order_id']?.toString(),
        expectedReturnAt: d['expected_return_at'] == null ? null : DateTime.tryParse(d['expected_return_at'].toString())?.toLocal(),
      );
}

/// السند قبل صرفه: ما اختاره أمين المخزون من الأصناف والعهدة والطلبات.
class IssueDraft {
  final Map<String, int> stock = {}; // رقم الصنف ← الكمية
  final Set<String> tools = {};
  final Set<String> requests = {};
  final Map<String, int> requestQty = {}; // كمية مختلفة عن المطلوبة، لو غيّرها أمين المخزون

  int qtyOf(PartRequest r) => requestQty[r.id] ?? r.quantity;

  void removeRequest(String id) {
    requests.remove(id);
    requestQty.remove(id);
  }

  int get count => stock.length + tools.length + requests.length;

  /// ما تأخذه الطلبات المختارة من رصيد الصنف نفسه، حتى لا يتجاوز المجموع المتوفر.
  int takenByRequests(String itemId, List<PartRequest> all) =>
      all.where((r) => requests.contains(r.id) && r.itemId == itemId).fold(0, (s, r) => s + qtyOf(r));

  /// يحذف ما لم يعد متاحًا بعد تحديث البيانات.
  void prune(List<InventoryItem> items, List<CustodyItem> custody, List<PartRequest> all) {
    stock.removeWhere((id, _) => !items.any((i) => i.id == id));
    tools.removeWhere((id) => !custody.any((c) => c.id == id && !c.isAssigned));
    requests.removeWhere((id) => !all.any((r) => r.id == id && r.status == PartRequestStatus.pendingIssue));
    requestQty.removeWhere((id, _) => !requests.contains(id));
  }

  List<Map<String, dynamic>> toLines(DateTime? toolsReturnAt) => [
        for (final id in requests) {'kind': 'request', 'partRequestId': id, if (requestQty[id] != null) 'quantity': requestQty[id]},
        for (final e in stock.entries) {'kind': 'stock', 'itemId': e.key, 'quantity': e.value},
        for (final id in tools) {'kind': 'custody', 'custodyItemId': id, if (toolsReturnAt != null) 'expectedReturnAt': toolsReturnAt.toUtc().toIso8601String()},
      ];
}
