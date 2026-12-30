/// طلب مشتريات معتمد لم يدخل المخزون بعد (GET /api/purchase-receipts).
class PurchaseReceipt {
  final String id;
  final String title;
  final double quantity;
  final String unit;
  final String status;
  final List<String> photos;
  final String? supplierName;
  final String? requestedBy;
  final String? itemId;

  PurchaseReceipt.fromApi(Map<String, dynamic> d)
      : id = d['id'].toString(),
        title = (d['title'] as String?) ?? '',
        quantity = double.tryParse(d['quantity'].toString()) ?? 1,
        unit = (d['unit'] as String?) ?? 'قطعة',
        status = (d['status'] as String?) ?? '',
        photos = ((d['photos'] as List?) ?? const []).map((e) => e.toString()).toList(),
        supplierName = d['supplier_name'] as String?,
        requestedBy = d['requested_by'] as String?,
        itemId = d['item_id']?.toString();

  String get quantityLabel => quantity == quantity.roundToDouble() ? '${quantity.toInt()}' : '$quantity';

  String get stageLabel => switch (status) {
        'arrived' => 'وصلت الورشة، ولم تدخل الرصيد',
        'ordered' => 'طُلبت من المورّد',
        _ => 'معتمدة، لم تُطلب بعد',
      };
}
