/// نماذج قسم "المخزون والقطع" الجديد بالصيانة — كتالوج أصناف [InventoryItem]
/// وطلبات قطع [PartRequest] يرفعها الفني وتمر اختياريًا بمرحلة تصميم قبل أن
/// يصرفها مسؤول المخزون فعليًا. راجع routes/inventory.js وschema.sql
/// (جدولا inventory_items وpart_requests) لشرح دورة الحالة الكاملة على
/// السيرفر — هذان النموذجان يعكسانها كما هي بلا أي منطق إضافي هنا.

class InventoryItem {
  final String id;
  final String name;
  final String? category;
  final String unit;
  final int quantity;
  final int? minQuantity;
  final String? notes;
  final String? supplierId;
  final String? supplierName;
  final String? siteId;
  final String? siteName;
  /// مسار صورة الصنف على السيرفر (مثل /uploads/inventory/xxx.jpg) — اجمعه مع kApiOrigin.
  final String? imagePath;
  /// الاسم بالإنجليزي ورقم القطعة والشركة المصنعة (طلب خالد 2026-12-19: التسمية عربي + إنجليزي).
  final String? nameEn;
  final String? partNo;
  final String? maker;
  /// النوع والمكينة من أقسام المخزون القابلة للتعديل [InventoryPlace] (طلب خالد 2026-12-27).
  /// [category] يبقى اسم النوع نفسه نصًا.
  final String? sectionId;
  final String? machineId;
  /// صور إضافية غير الصورة الرئيسية [imagePath].
  final List<String> extraPhotos;
  /// غير فارغ = الصنف يحتاج مراجعة (عدد أو اسم غير مؤكد).
  final String? reviewNote;

  const InventoryItem({
    required this.id,
    required this.name,
    this.category,
    required this.unit,
    required this.quantity,
    this.minQuantity,
    this.notes,
    this.supplierId,
    this.supplierName,
    this.siteId,
    this.siteName,
    this.imagePath,
    this.nameEn,
    this.partNo,
    this.maker,
    this.sectionId,
    this.machineId,
    this.extraPhotos = const [],
    this.reviewNote,
  });

  /// نفس الصنف برصيد مختلف (تحديث متفائل بعد صرف/إرجاع قطعة).
  InventoryItem withQuantity(int value) => InventoryItem(
        id: id,
        name: name,
        category: category,
        unit: unit,
        quantity: value,
        minQuantity: minQuantity,
        notes: notes,
        supplierId: supplierId,
        supplierName: supplierName,
        siteId: siteId,
        siteName: siteName,
        imagePath: imagePath,
        nameEn: nameEn,
        partNo: partNo,
        maker: maker,
        sectionId: sectionId,
        machineId: machineId,
        extraPhotos: extraPhotos,
        reviewNote: reviewNote,
      );

  List<String> get allPhotos => [if (imagePath != null && imagePath!.isNotEmpty) imagePath!, ...extraPhotos];

  /// نص البحث: العربي والإنجليزي ورقم القطعة والشركة والفئة.
  String get searchText => [name, nameEn, partNo, maker, category].whereType<String>().join(' ');

  /// منخفض — الكمية المتوفرة عند أو تحت الحد الأدنى المحدَّد (لو حُدِّد أصلًا).
  bool get isLow => minQuantity != null && quantity <= minQuantity!;

  factory InventoryItem.fromApi(Map<String, dynamic> d) => InventoryItem(
        id: d['id'].toString(),
        name: (d['name'] as String?) ?? '',
        category: d['category'] as String?,
        unit: (d['unit'] as String?) ?? 'قطعة',
        quantity: (d['quantity'] as num?)?.round() ?? 0,
        minQuantity: (d['min_quantity'] as num?)?.round(),
        notes: d['notes'] as String?,
        supplierId: d['supplier_id']?.toString(),
        supplierName: d['supplier_name'] as String?,
        siteId: d['site_id']?.toString(),
        siteName: d['site_name'] as String?,
        imagePath: d['image_path'] as String?,
        nameEn: _blank(d['name_en']),
        partNo: _blank(d['part_no']),
        maker: _blank(d['maker']),
        sectionId: d['section_id']?.toString(),
        machineId: d['machine_id']?.toString(),
        extraPhotos: ((d['extra_photos'] as List?) ?? const []).map((e) => e.toString()).toList(),
        reviewNote: _blank(d['review_note']),
      );
}

/// قسم من أقسام المخزون: مجموعة رئيسية (نوع بلا أب)، أو نوع قطعة داخل مجموعة،
/// أو مكينة. راجع services/inventorySections.js على السيرفر.
class InventoryPlace {
  final String id;
  final bool isMachine;
  final String? parentId;
  final String name;
  final bool hidden;

  const InventoryPlace({required this.id, required this.isMachine, this.parentId, required this.name, this.hidden = false});

  factory InventoryPlace.fromApi(Map<String, dynamic> d) => InventoryPlace(
        id: d['id'].toString(),
        isMachine: d['kind'] == 'machine',
        parentId: d['parent_id']?.toString(),
        name: (d['name'] as String?) ?? '',
        hidden: d['hidden'] == true,
      );
}

String? _blank(dynamic v) {
  final s = v?.toString().trim() ?? '';
  return s.isEmpty ? null : s;
}

/// حركة واحدة في سجل حركات المخزون [InventoryMovement] — عرض للمراجعة
/// والتدقيق فقط (سجل دائم لا يُعدَّل من التطبيق)، يعكس جدول
/// inventory_movements على السيرفر كما هو. راجع services/inventoryMovements.js
/// (logMovement) وroutes/inventory.js وroutes/custody.js لشرح متى تُنشأ كل
/// حركة. ستة أنواع (بعد أن كانت أربعة) — الأنواع الجديدة الأربعة الأخيرة
/// (custodyIssue/custodyReturn/stockReconciliation) تُضاف هنا لتطابق تصنيف
/// نظام "مخزني بلس" المرجعي بالضبط: توريد، صرف استهلاكي، صرف معدات،
/// إعادة معدات، تسوية جرد، تعديل مخزون.
enum InventoryMovementType {
  supply,
  consumableIssue,
  custodyIssue,
  custodyReturn,
  stockReconciliation,
  stockAdjustment,
}

InventoryMovementType _movementTypeFromApi(String? s) {
  switch (s) {
    case 'supply':
      return InventoryMovementType.supply;
    case 'consumable_issue':
      return InventoryMovementType.consumableIssue;
    case 'custody_issue':
      return InventoryMovementType.custodyIssue;
    case 'custody_return':
      return InventoryMovementType.custodyReturn;
    case 'stock_reconciliation':
      return InventoryMovementType.stockReconciliation;
    default: // stock_adjustment
      return InventoryMovementType.stockAdjustment;
  }
}

/// مصدر الحركة — 'inventory' (كتالوج المخزون الاستهلاكي) أو 'custody'
/// (كتالوج العهدة). حركات العهدة بلا كمية رقمية أصلًا (quantityDelta/
/// quantityAfter تُترك null من السيرفر لها) — كل عدة عنصر واحد بحالة
/// متاح/مُسلَّم لا رصيد له.
enum InventoryMovementSource { inventory, custody }

InventoryMovementSource _movementSourceFromApi(String? s) =>
    s == 'custody' ? InventoryMovementSource.custody : InventoryMovementSource.inventory;

class InventoryMovement {
  final String id;
  final String? itemId;
  final String itemName;
  final InventoryMovementType type;
  final InventoryMovementSource source;
  final int? quantityDelta;
  final int? quantityAfter;
  final String? partRequestId;
  final String performedBy;
  final String? notes;
  final DateTime createdAt;

  const InventoryMovement({
    required this.id,
    this.itemId,
    required this.itemName,
    required this.type,
    required this.source,
    this.quantityDelta,
    this.quantityAfter,
    this.partRequestId,
    required this.performedBy,
    this.notes,
    required this.createdAt,
  });

  factory InventoryMovement.fromApi(Map<String, dynamic> d) => InventoryMovement(
        id: d['id'].toString(),
        itemId: d['item_id']?.toString(),
        itemName: (d['item_name'] as String?) ?? '',
        type: _movementTypeFromApi(d['type'] as String?),
        source: _movementSourceFromApi(d['source'] as String?),
        quantityDelta: (d['quantity_delta'] as num?)?.round(),
        quantityAfter: (d['quantity_after'] as num?)?.round(),
        partRequestId: d['part_request_id']?.toString(),
        performedBy: (d['performed_by'] as String?) ?? '',
        notes: d['notes'] as String?,
        createdAt: DateTime.tryParse(d['created_at']?.toString() ?? '') ?? DateTime.now(),
      );
}

/// حالة طلب القطعة — تطابق عمود status في part_requests على السيرفر تمامًا.
enum PartRequestStatus { pendingDesign, pendingIssue, issued, returned }

PartRequestStatus _statusFromApi(String? s) {
  switch (s) {
    case 'pending_design':
      return PartRequestStatus.pendingDesign;
    case 'issued':
      return PartRequestStatus.issued;
    case 'returned':
      return PartRequestStatus.returned;
    default: // pending_issue
      return PartRequestStatus.pendingIssue;
  }
}

class PartRequest {
  final String id;
  final String? itemId;
  final String itemName;
  final int quantity;
  final String? workOrderId;
  final String? workOrderDescription;
  final String? notes;
  final bool needsDesign;
  final PartRequestStatus status;
  final String requestedBy;
  final String? requestedByUserId;
  final DateTime createdAt;

  final String? designFileUrl;
  final String? designNotes;
  final String? designedBy;
  final DateTime? designedAt;

  final String? issuedBy;
  final DateTime? issuedAt;

  final DateTime? returnedAt;
  final String? returnNotes;

  // بيانات البلاغ (الخط والماكينة) وطلب المشتريات المحوّل إليه (2026-12-17).
  final String? lineName;
  final String? equipmentName;
  final String? purchaseRequestId;
  final String? purchaseStatus;
  final String? purchaseResult;
  final bool purchaseApproved;
  final String? sentToPurchaseBy;

  /// صور الفني مع الطلب (مسارات /uploads/part-requests/...) — 2026-12-19.
  final List<String> photos;

  const PartRequest({
    required this.id,
    this.itemId,
    required this.itemName,
    required this.quantity,
    this.workOrderId,
    this.workOrderDescription,
    this.notes,
    required this.needsDesign,
    required this.status,
    required this.requestedBy,
    this.requestedByUserId,
    required this.createdAt,
    this.designFileUrl,
    this.designNotes,
    this.designedBy,
    this.designedAt,
    this.issuedBy,
    this.issuedAt,
    this.returnedAt,
    this.returnNotes,
    this.lineName,
    this.equipmentName,
    this.purchaseRequestId,
    this.purchaseStatus,
    this.purchaseResult,
    this.purchaseApproved = false,
    this.sentToPurchaseBy,
    this.photos = const [],
  });

  String get workOrderWhere => [lineName, equipmentName].whereType<String>().where((s) => s.trim().isNotEmpty).join(' — ');

  /// مرحلة طلب المشتريات المحوّل بنص عربي (أعمدة لوحة المشتريات + الاعتماد).
  String get purchaseStageLabel {
    switch (purchaseStatus) {
      case 'requested':
        return purchaseApproved ? 'معتمد، بانتظار الطلب من المورّد' : 'بانتظار اعتماد المشتريات';
      case 'ordered':
        return 'تم الطلب من المورّد';
      case 'arrived':
        return 'وصلت لورشة الصيانة';
      case 'verified':
        return purchaseResult == 'rejected' ? 'تم التحقق: مرفوضة' : 'تم التحقق: جاهزة للصرف';
      case null:
        return 'حُذف من المشتريات';
      default:
        return purchaseStatus!;
    }
  }

  factory PartRequest.fromApi(Map<String, dynamic> d) => PartRequest(
        id: d['id'].toString(),
        itemId: d['item_id']?.toString(),
        itemName: (d['item_name'] as String?) ?? '',
        quantity: (d['quantity'] as num?)?.round() ?? 1,
        workOrderId: d['work_order_id']?.toString(),
        workOrderDescription: d['work_order_description'] as String?,
        notes: d['notes'] as String?,
        needsDesign: (d['needs_design'] as bool?) ?? false,
        status: _statusFromApi(d['status'] as String?),
        requestedBy: (d['requested_by'] as String?) ?? '',
        requestedByUserId: d['requested_by_user']?.toString(),
        createdAt: DateTime.tryParse(d['created_at']?.toString() ?? '') ?? DateTime.now(),
        designFileUrl: d['design_file_url'] as String?,
        designNotes: d['design_notes'] as String?,
        designedBy: d['designed_by'] as String?,
        designedAt: d['designed_at'] == null ? null : DateTime.tryParse(d['designed_at'].toString()),
        issuedBy: d['issued_by'] as String?,
        issuedAt: d['issued_at'] == null ? null : DateTime.tryParse(d['issued_at'].toString()),
        returnedAt: d['returned_at'] == null ? null : DateTime.tryParse(d['returned_at'].toString()),
        returnNotes: d['return_notes'] as String?,
        lineName: d['line_name_wo'] as String?,
        equipmentName: d['equipment_name_wo'] as String?,
        purchaseRequestId: d['purchase_request_id']?.toString(),
        purchaseStatus: d['purchase_status'] as String?,
        purchaseResult: d['purchase_result'] as String?,
        purchaseApproved: d['purchase_approved_at'] != null,
        sentToPurchaseBy: d['sent_to_purchase_by'] as String?,
        photos: (d['photos'] as List?)?.map((e) => e.toString()).toList() ?? const [],
      );
}
