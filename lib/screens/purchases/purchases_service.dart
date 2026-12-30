import 'package:flutter/foundation.dart';

import '../../services/api_client.dart';
import '../../services/constants.dart';
import 'purchases_strings.dart';

/// أعمدة لوحة المشتريات بالترتيب (نفس قيم status على السيرفر — routes/purchases.js).
const List<String> kPurchaseStatuses = ['requested', 'ordered', 'arrived', 'verified'];

/// عمود اللوحة الأول (طلب خالد 2026-12-17): طلبات «مشتريات مطلوبة» التي لم يعتمدها
/// عبدالإله أو محمد بعد. ليس حالة في السيرفر (status يبقى requested)، بل approved_at فارغ.
const String kPendingColumn = 'pending';
const List<String> kBoardColumns = [kPendingColumn, ...kPurchaseStatuses];

double _d(dynamic v, [double fallback = 0]) {
  if (v == null) return fallback;
  if (v is num) return v.toDouble();
  return double.tryParse(v.toString()) ?? fallback;
}

String? _s(dynamic v) {
  if (v == null) return null;
  final s = v.toString().trim();
  return s.isEmpty ? null : s;
}

DateTime? _dt(dynamic v) {
  final s = _s(v);
  if (s == null) return null;
  return DateTime.tryParse(s)?.toLocal();
}

/// تاريخ بلا وقت ("2026-12-20" أو "2026-12-20T00:00:00.000Z") — نأخذ اليوم كما هو.
DateTime? _day(dynamic v) {
  final s = _s(v);
  if (s == null || s.length < 10) return null;
  return DateTime.tryParse(s.substring(0, 10));
}

class PurchaseRequest {
  final String id;
  final String title;
  final String description;
  final double quantity;
  final String unit;
  final String priority;
  final String status;
  final String? result;
  final String? resultNotes;
  final List<String> photos;
  final String? workOrderId;
  final String? workOrderDescription;
  final String? workOrderEquipment;
  /// المكلّف بالشراء (2026-12-24): مهند أو أحمد السراجي، أو null.
  final String? assignedToUser;
  final String? assignedToName;
  final String? inventoryItemId;
  final String? inventoryItemName;
  final String? equipmentName;
  /// نوع الطلب (2026-12-16): consumable (عدة استهلاكية) | machine_part (قطعة لمكينة) | null (طلب قديم).
  final String? itemKind;
  final String? equipmentId;
  final DateTime? neededBy;
  final String? supplierId;
  final String? supplierName;
  final String? poNumber;
  final DateTime? expectedArrival;
  final double? cost;
  final bool addedToInventory;
  final bool overdue;
  final String createdBy;
  final DateTime createdAt;
  final DateTime? orderedAt;
  final DateTime? arrivedAt;
  final DateTime? verifiedAt;
  /// اعتماد الطلب (2026-12-17). [awaitingApproval] صحيح فقط لو السيرفر يدعم الاعتماد
  /// (يرسل approved_at) والطلب في «مشتريات مطلوبة» ولم يُعتمد بعد.
  final DateTime? approvedAt;
  final String? approvedByName;
  final bool awaitingApproval;

  /// العمود الذي يظهر فيه الكرت في اللوحة.
  String get boardColumn => awaitingApproval ? kPendingColumn : status;

  PurchaseRequest({
    required this.id,
    required this.title,
    required this.description,
    required this.quantity,
    required this.unit,
    required this.priority,
    required this.status,
    required this.result,
    required this.resultNotes,
    required this.photos,
    required this.workOrderId,
    required this.workOrderDescription,
    required this.inventoryItemId,
    required this.inventoryItemName,
    required this.equipmentName,
    required this.itemKind,
    required this.equipmentId,
    required this.neededBy,
    required this.supplierId,
    required this.supplierName,
    required this.poNumber,
    required this.expectedArrival,
    required this.cost,
    required this.addedToInventory,
    required this.overdue,
    required this.createdBy,
    required this.createdAt,
    required this.orderedAt,
    required this.arrivedAt,
    required this.verifiedAt,
    this.workOrderEquipment,
    this.assignedToUser,
    this.assignedToName,
    this.approvedAt,
    this.approvedByName,
    this.awaitingApproval = false,
  });

  /// متى دخل الكرت عموده الحالي.
  DateTime get enteredColumnAt {
    if (status == 'ordered') return orderedAt ?? createdAt;
    if (status == 'arrived') return arrivedAt ?? orderedAt ?? createdAt;
    if (status == 'verified') return verifiedAt ?? createdAt;
    return createdAt;
  }

  /// أيام بقاء الكرت في عموده الحالي.
  int get daysInColumn => DateTime.now().difference(enteredColumnAt).inDays;

  /// طلب خالد 2026-12-13: المهمة التي تتأخر أكثر من ٣ أيام في نفس العمود تتحوّل للأحمر
  /// (ما عدا «تم التحقق» لأنه نهاية الدورة).
  static const int delayDays = 3;
  bool get isDelayed => status != 'verified' && daysInColumn > delayDays;

  bool get isUrgent => priority == 'urgent';

  /// روابط الصور الكاملة (السيرفر يرجع مسارًا نسبيًا مثل /uploads/purchases/x.jpg).
  List<String> get photoUrls => photos.map((p) => p.startsWith('http') ? p : '$kApiOrigin$p').toList();

  factory PurchaseRequest.fromApi(Map<String, dynamic> d) => PurchaseRequest(
        id: d['id'].toString(),
        title: _s(d['title']) ?? '',
        description: _s(d['description']) ?? '',
        quantity: _d(d['quantity'], 1),
        unit: _s(d['unit']) ?? 'قطعة',
        priority: _s(d['priority']) ?? 'normal',
        status: _s(d['status']) ?? 'requested',
        result: _s(d['result']),
        resultNotes: _s(d['result_notes']),
        photos: (d['photos'] is List) ? (d['photos'] as List).map((e) => e.toString()).toList() : const [],
        workOrderId: _s(d['work_order_id']),
        workOrderDescription: _s(d['work_order_description']),
        inventoryItemId: _s(d['inventory_item_id']),
        inventoryItemName: _s(d['inventory_item_name']),
        equipmentName: _s(d['equipment_name']),
        itemKind: _s(d['item_kind']),
        equipmentId: _s(d['equipment_id']),
        neededBy: _day(d['needed_by']),
        supplierId: _s(d['supplier_id']),
        supplierName: _s(d['supplier_name']),
        poNumber: _s(d['po_number']),
        expectedArrival: _day(d['expected_arrival']),
        cost: d['cost'] == null ? null : _d(d['cost']),
        addedToInventory: d['added_to_inventory'] == true,
        overdue: d['overdue'] == true,
        createdBy: _s(d['created_by_name']) ?? _s(d['created_by']) ?? '',
        createdAt: _dt(d['created_at']) ?? DateTime.now(),
        orderedAt: _dt(d['ordered_at']),
        arrivedAt: _dt(d['arrived_at']),
        verifiedAt: _dt(d['verified_at']),
        workOrderEquipment: _s(d['work_order_equipment']),
        assignedToUser: _s(d['assigned_to_user']),
        assignedToName: _s(d['assigned_to_name']),
        approvedAt: _dt(d['approved_at']),
        approvedByName: _s(d['approved_by_name']),
        awaitingApproval: d.containsKey('approved_at') && d['approved_at'] == null && (_s(d['status']) ?? 'requested') == 'requested',
      );
}

class PurchaseEvent {
  final String action;
  final String? fromStatus;
  final String? toStatus;
  final String? result;
  final String? note;
  final String byName;
  final DateTime at;

  PurchaseEvent({
    required this.action,
    required this.fromStatus,
    required this.toStatus,
    required this.result,
    required this.note,
    required this.byName,
    required this.at,
  });

  factory PurchaseEvent.fromApi(Map<String, dynamic> d) => PurchaseEvent(
        action: _s(d['action']) ?? '',
        fromStatus: _s(d['from_status']),
        toStatus: _s(d['to_status']),
        result: _s(d['result']),
        note: _s(d['note']),
        byName: _s(d['by_name']) ?? '',
        at: _dt(d['created_at']) ?? DateTime.now(),
      );
}

class PurchaseOption {
  final String id;
  final String label;
  const PurchaseOption(this.id, this.label);
}

/// أمر عمل في قائمة «أمر العمل المرتبط». الوصف أولًا: الرقم واسم المعدة وحدهما لا يعرّفان
/// المهمة (أغلب المهام العامة اسم معدتها «مهمة داخلية»).
class PurchaseWorkOrder {
  final String id;
  final String description;
  final String? equipment;
  final DateTime? createdAt;
  const PurchaseWorkOrder({required this.id, required this.description, this.equipment, this.createdAt});

  /// الوصف بسطر واحد.
  String get summary {
    final d = description.replaceAll(RegExp(r'\s+'), ' ').trim();
    return d.isEmpty ? (equipment ?? '') : d;
  }
}

class PurchasesMeta {
  final bool canCreate;
  final bool canMove;
  final bool canManage;
  /// تعديل/حذف الطلب: الإدارة + قسم المشتريات (طلب خالد 2026-12-14). سيرفر أقدم لا يرسلهما → canManage.
  final bool canEdit;
  final bool canDelete;
  /// اعتماد الطلب قبل طلب القطعة: عبدالإله هائل ومحمد صلاح (إعداد purchase_approver_user_ids).
  final bool canApprove;
  /// يرى الطلبات المكلّف بها فقط (القيد على السيرفر) — مهند، طلب خالد 2026-12-30.
  final bool ownOnly;
  final List<PurchaseOption> suppliers;
  final List<PurchaseWorkOrder> workOrders;
  final List<PurchaseOption> inventoryItems;
  final Map<String, String> workOrderEquipment;
  /// قائمة المكائن (جدول equipment في قسم الإنتاج) لاختيار مكينة قطعة الغيار.
  final List<PurchaseOption> machines;
  /// من يمكن تكليفه بالشراء (قسم المشتريات). فارغة لو السيرفر أقدم → لا تظهر الخانة.
  final List<PurchaseOption> assignees;

  PurchasesMeta({
    required this.canCreate,
    required this.canMove,
    required this.canManage,
    required this.canEdit,
    required this.canDelete,
    this.canApprove = false,
    this.ownOnly = false,
    required this.suppliers,
    required this.workOrders,
    required this.inventoryItems,
    required this.workOrderEquipment,
    this.machines = const [],
    this.assignees = const [],
  });

  factory PurchasesMeta.fromApi(Map<String, dynamic> d) {
    final p = (d['permissions'] as Map?) ?? const {};
    List<Map<String, dynamic>> list(String k) =>
        (d[k] is List) ? (d[k] as List).whereType<Map<String, dynamic>>().toList() : const [];
    final equipment = <String, String>{};
    final wos = list('workOrders').map((w) {
      final id = w['id'].toString();
      final eq = _s(w['equipment_name']);
      if (eq != null) equipment[id] = eq;
      final code = _s(w['equipment_code']);
      return PurchaseWorkOrder(
        id: id,
        description: _s(w['description']) ?? '',
        equipment: eq == null ? null : (code == null ? eq : '$code — $eq'),
        createdAt: _dt(w['created_at']),
      );
    }).toList();
    return PurchasesMeta(
      canCreate: p['canCreate'] == true,
      canMove: p['canMove'] == true,
      canManage: p['canManage'] == true,
      canEdit: (p['canEdit'] ?? p['canManage']) == true,
      canDelete: (p['canDelete'] ?? p['canManage']) == true,
      canApprove: p['canApprove'] == true,
      ownOnly: p['ownOnly'] == true,
      suppliers: list('suppliers').map((s) => PurchaseOption(s['id'].toString(), _s(s['name']) ?? '')).toList(),
      workOrders: wos,
      inventoryItems: list('inventoryItems').map((s) => PurchaseOption(s['id'].toString(), _s(s['name']) ?? '')).toList(),
      workOrderEquipment: equipment,
      assignees: list('assignees').map((s) => PurchaseOption(s['id'].toString(), _s(s['name']) ?? '')).toList(),
      machines: list('machines').map((s) => PurchaseOption(s['id'].toString(), _s(s['name']) ?? '')).toList(),
    );
  }
}

/// طلبات قسم المشتريات (/api/purchases). كل الدوال ترمي [ApiException] برسالة عربية من السيرفر.
class PurchasesService {
  PurchasesService._();
  static final PurchasesService instance = PurchasesService._();
  static final ApiClient _api = ApiClient.instance;

  /// هل يرى المستخدم الحالي قسم المشتريات؟ null = لم يُتحقق بعد. يُستخدم لإظهار
  /// زر القسم لمهند وأحمد السراجي (دوراهما خارج الصيانة)، والقيد الملزم على السيرفر.
  final ValueNotifier<PurchasesMeta?> access = ValueNotifier<PurchasesMeta?>(null);
  String? _checkedToken;
  DateTime _checkedAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _checking = false;

  /// يسأل السيرفر مرة لكل رمز دخول، ويعيد كل ٥ دقائق. لا يرمي.
  Future<void> ensureAccess({bool force = false}) async {
    final token = _api.token;
    if (token == null) {
      _checkedToken = null;
      access.value = null;
      return;
    }
    final same = token == _checkedToken;
    if (_checking || (!force && same && DateTime.now().difference(_checkedAt).inMinutes < 5)) return;
    _checking = true;
    if (!same) access.value = null;
    try {
      final meta = await fetchMeta();
      if (token != _api.token) return;
      access.value = meta;
      _checkedToken = token;
      _checkedAt = DateTime.now();
    } on ApiException catch (e) {
      if (e.statusCode == 403 || e.statusCode == 404) {
        access.value = null;
        _checkedToken = token;
        _checkedAt = DateTime.now();
      }
    } catch (_) {
      // لا اتصال: نحاول لاحقًا.
    } finally {
      _checking = false;
    }
  }

  bool get hasAccess => access.value != null;

  Future<PurchasesMeta> fetchMeta() async {
    final data = await _api.get('/purchases/meta');
    return PurchasesMeta.fromApi(data as Map<String, dynamic>);
  }

  Future<Map<String, List<PurchaseRequest>>> fetchBoard({String? q, String? priority, String? workOrderId}) async {
    final query = <String, dynamic>{};
    if (q != null && q.trim().isNotEmpty) query['q'] = q.trim();
    if (priority != null) query['priority'] = priority;
    if (workOrderId != null) query['work_order_id'] = workOrderId;
    final data = await _api.get('/purchases', query: query.isEmpty ? null : query);
    final out = {for (final s in kBoardColumns) s: <PurchaseRequest>[]};
    final cols = (data is Map && data['columns'] is List) ? data['columns'] as List : const [];
    for (final c in cols.whereType<Map<String, dynamic>>()) {
      final status = c['status']?.toString();
      if (status == null || !out.containsKey(status)) continue;
      final cards = (c['cards'] is List) ? c['cards'] as List : const [];
      for (final card in cards.whereType<Map<String, dynamic>>().map(PurchaseRequest.fromApi)) {
        out[card.boardColumn]!.add(card);
      }
    }
    return out;
  }

  Future<(PurchaseRequest, List<PurchaseEvent>)> fetchOne(String id) async {
    final data = await _api.get('/purchases/$id') as Map<String, dynamic>;
    final events = (data['events'] is List)
        ? (data['events'] as List).whereType<Map<String, dynamic>>().map(PurchaseEvent.fromApi).toList()
        : <PurchaseEvent>[];
    return (PurchaseRequest.fromApi(data['purchase'] as Map<String, dynamic>), events);
  }

  Future<PurchaseRequest> create(Map<String, dynamic> body) async {
    final data = await _api.post('/purchases', body) as Map<String, dynamic>;
    return PurchaseRequest.fromApi(data['purchase'] as Map<String, dynamic>);
  }

  Future<PurchaseRequest> update(String id, Map<String, dynamic> body) async {
    final data = await _api.patch('/purchases/$id', body) as Map<String, dynamic>;
    return PurchaseRequest.fromApi(data['purchase'] as Map<String, dynamic>);
  }

  /// نقل الكرت — راجع PATCH /api/purchases/:id/move على السيرفر لكل الحقول.
  /// يرجع نصًا للمستخدم لو دخلت الكمية المخزون مع النقل (عند «وصلت القطعة»)، وإلا null.
  Future<String?> move(String id, Map<String, dynamic> body) async {
    final data = await _api.patch('/purchases/$id/move', body) as Map<String, dynamic>;
    final a = data['added_to_inventory'];
    if (a is! Map) return null;
    // القفز إلى «تم التحقق» قبل الوصول يوقف الكرت في «وصلت القطعة» (السيرفر يقرر).
    final p = data['purchase'];
    final stays = p is Map && p['status'] == 'arrived' && body['status'] != 'arrived';
    return '${tr('stock_added')}: ${a['itemName']} +${a['quantity']}${stays ? '، ${tr('stays_arrived')}' : ''}';
  }

  Future<PurchaseRequest> approve(String id, {String? note, String? assignee}) async {
    final data = await _api.post('/purchases/$id/approve', {
      if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
      if (assignee != null) 'assigned_to_user': assignee,
    }) as Map<String, dynamic>;
    return PurchaseRequest.fromApi(data['purchase'] as Map<String, dynamic>);
  }

  Future<void> reject(String id, String note) async {
    await _api.post('/purchases/$id/reject', {'note': note});
  }

  Future<void> remove(String id) async {
    await _api.delete('/purchases/$id');
  }
}
