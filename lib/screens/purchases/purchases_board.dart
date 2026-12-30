import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../../services/api_client.dart';
import '../../theme/app_theme.dart';
import 'purchase_detail_screen.dart';
import 'purchase_form_screen.dart';
import 'purchase_invoices_service.dart';
import 'purchase_move_dialogs.dart';
import 'purchases_service.dart';
import 'purchases_strings.dart';

/// لون قسم المشتريات (برتقالي محروق، متمايز عن كحلي الصيانة وبنفسجي المخزون).
const Color kPurchasesColor = Color(0xFFB5541C);

/// لون الكرت المتأخر (أكثر من ٣ أيام في نفس العمود).
const Color kDelayedRed = Color(0xFFC62828);
const Color kDelayedBg = Color(0xFFFDECEC);

/// كرت وصلت قطعته ولم تُرفع فاتورته بعد: غامق حتى تُضاف الفاتورة (طلب خالد 2026-12-14).
/// التأخر يبقى ظاهرًا كإطار أحمر فوق اللون الغامق.
const Color kNoInvoiceBg = Color(0xFF353C47);
const Color kNoInvoiceRed = Color(0xFFFF6B6B);

/// لون عمود «بانتظار الاعتماد» (2026-12-17).
const Color kPendingColor = Color(0xFF6D28D9);

Color statusColor(String status) {
  switch (status) {
    case kPendingColumn:
      return kPendingColor;
    case 'ordered':
      return const Color(0xFFB45309);
    case 'arrived':
      return const Color(0xFF1D5FA8);
    case 'verified':
      return AppColors.successText;
    default:
      return AppColors.textSecondary;
  }
}

/// شاشة كاملة للوحة المشتريات — يفتحها قسم المشتريات (مهند، أحمد) من زر الأداة،
/// ومن إشعارات المشتريات.
class PurchasesBoardScreen extends StatelessWidget {
  const PurchasesBoardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: PurchasesLang.code,
      builder: (context, _, __) => Directionality(
        textDirection: PurchasesLang.direction,
        child: Scaffold(
          appBar: AppBar(
            title: Text(tr('purchases'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
            actions: const [PurchasesLangButton()],
          ),
          body: const Padding(
            padding: EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: PurchasesBoard(),
          ),
        ),
      ),
    );
  }
}

/// زر تبديل لغة قسم المشتريات (عربي / English).
class PurchasesLangButton extends StatelessWidget {
  const PurchasesLangButton({super.key});

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      onPressed: PurchasesLang.toggle,
      icon: const Icon(Icons.translate, size: 18),
      label: Text(tr('language')),
    );
  }
}

/// يفتح نموذج «مهمة مشتريات» جديدة. يرجع true لو أُنشئ طلب.
Future<bool> openNewPurchase(BuildContext context, {String? workOrderId}) async {
  final created = await Navigator.of(context).push<bool>(
    MaterialPageRoute(builder: (_) => PurchaseFormScreen(workOrderId: workOrderId)),
  );
  return created == true;
}

/// لوحة الأعمدة الأربعة مع السحب والإفلات. تُضمَّن داخل لوحة الصيانة (تبويب «المشتريات»)
/// وداخل [PurchasesBoardScreen].
class PurchasesBoard extends StatefulWidget {
  const PurchasesBoard({super.key});

  @override
  State<PurchasesBoard> createState() => PurchasesBoardState();
}

class PurchasesBoardState extends State<PurchasesBoard> {
  final _service = PurchasesService.instance;
  Map<String, List<PurchaseRequest>> _columns = {for (final s in kBoardColumns) s: <PurchaseRequest>[]};
  PurchasesMeta? _meta;
  bool _loading = true;
  String? _error;
  final Set<String> _busy = {};
  final _searchCtrl = TextEditingController();
  bool _urgentOnly = false;
  bool _awaitingInvoiceOnly = false;
  /// تبويب المكلّف: null الكل، '' بدون مكلّف، وغيرها رقم حساب المكلّف.
  String? _assignee;
  /// حالة فاتورة كل كرت (missing | review | approved) من /purchase-invoices/board-status.
  Map<String, String> _invoiceStatus = const {};
  Timer? _timer;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    PurchasesLang.load();
    reload();
    // تحديث تلقائي كل ٣٠ ثانية (لو نقل شخص آخر كرتًا).
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => reload(silent: true));
  }

  @override
  void dispose() {
    _timer?.cancel();
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> reload({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    try {
      final results = await Future.wait([
        _service.fetchBoard(q: _searchCtrl.text, priority: _urgentOnly ? 'urgent' : null),
        PurchaseInvoicesService.instance.fetchBoardStatus(),
        if (_meta == null || !silent) _service.fetchMeta(),
      ]);
      if (!mounted) return;
      setState(() {
        _columns = results[0] as Map<String, List<PurchaseRequest>>;
        _invoiceStatus = results[1] as Map<String, String>;
        if (results.length > 2) _meta = results[2] as PurchasesMeta;
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        if (!silent) _error = e.toString();
        _loading = false;
      });
    }
  }

  void _say(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  /// نقل كرت إلى [to] (قبل الكرت [beforeId] لو أُفلت فوق كرت). يفتح النافذة المطلوبة
  /// للعمود: المورّد عند «تم الطلب»، النتيجة عند «تم التحقق»، والسبب عند الرجوع للخلف.
  Future<void> moveCard(PurchaseRequest card, String to, {String? beforeId}) async {
    final meta = _meta;
    if (meta == null || !meta.canMove) return;
    if (card.awaitingApproval) {
      _say(tr('needs_approval_first'));
      return;
    }
    if (card.status == to && beforeId == null) return;
    final dir = kPurchaseStatuses.indexOf(to) - kPurchaseStatuses.indexOf(card.status);
    if (dir < 0 && !meta.canManage) {
      _say(PurchasesLang.isEn ? 'Only management can move a card back' : 'الرجوع لعمود سابق للإدارة فقط');
      return;
    }
    final body = await collectMoveDetails(context, card: card, to: to, meta: meta);
    if (body == null) return; // أُلغي
    final invoice = takeMoveInvoice(body);
    body['status'] = to;
    body['from_status'] = card.status;
    if (beforeId != null && beforeId != card.id) body['before_id'] = beforeId;

    // تحديث فوري للواجهة ثم تأكيد من السيرفر.
    final previous = _columns.map((k, v) => MapEntry(k, List<PurchaseRequest>.from(v)));
    setState(() {
      _busy.add(card.id);
      _columns[card.boardColumn]!.removeWhere((c) => c.id == card.id);
      final target = _columns[to]!;
      final idx = beforeId == null ? 0 : target.indexWhere((c) => c.id == beforeId);
      target.insert(idx < 0 ? 0 : idx, card);
    });
    try {
      final added = await _service.move(card.id, body);
      if (added != null && mounted) _say(added);
      if (invoice != null) {
        final msg = await uploadMoveInvoice(card.id, invoice);
        if (mounted) _say(msg);
      }
      await reload(silent: true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _columns = previous);
      _say(e.statusCode == 409 ? tr('conflict') : e.message);
      if (e.statusCode == 409) reload(silent: true);
    } finally {
      if (mounted) setState(() => _busy.remove(card.id));
    }
  }

  Future<void> _openDetails(PurchaseRequest card) async {
    final meta = _meta;
    if (meta == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => PurchaseDetailScreen(id: card.id, initial: card)),
    );
    if (mounted) reload(silent: true);
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: PurchasesLang.code,
      builder: (context, _, __) => Directionality(textDirection: PurchasesLang.direction, child: _build(context)),
    );
  }

  Widget _build(BuildContext context) {
    final meta = _meta;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 40,
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (_) {
                    _debounce?.cancel();
                    _debounce = Timer(const Duration(milliseconds: 400), () => reload(silent: true));
                  },
                  decoration: InputDecoration(
                    hintText: tr('search'),
                    prefixIcon: const Icon(Icons.search, size: 20),
                    isDense: true,
                    filled: true,
                    fillColor: AppColors.surface,
                    contentPadding: const EdgeInsets.symmetric(vertical: 8),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppColors.border)),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppColors.border)),
                  ),
                ),
              ),
            ),
            IconButton(tooltip: tr('refresh'), onPressed: () => reload(), icon: const Icon(Icons.refresh)),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  spacing: 6,
                  children: [
                    FilterChip(
                      visualDensity: VisualDensity.compact,
                      label: Text(tr('urgent')),
                      selected: _urgentOnly,
                      onSelected: (v) {
                        setState(() => _urgentOnly = v);
                        reload(silent: true);
                      },
                    ),
                    if (_invoiceStatus.isNotEmpty)
                      FilterChip(
                        visualDensity: VisualDensity.compact,
                        label: Text('${tr('invoice_missing')} ${pNum(_invoiceStatus.values.where((v) => v == 'missing').length)}'),
                        selected: _awaitingInvoiceOnly,
                        onSelected: (v) => setState(() => _awaitingInvoiceOnly = v),
                      ),
                    // تلميح السحب للشاشة العريضة فقط، فالجوال فيه قائمة النقل على الكرت.
                    if (meta != null && MediaQuery.of(context).size.width >= 700)
                      Text(meta.canMove ? (kIsWeb ? tr('drag_hint') : tr('drag_hint_touch')) : tr('read_only'), style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                  ],
                ),
              ),
            ),
            if (meta?.canCreate == true)
              TextButton.icon(
                onPressed: () async {
                  if (await openNewPurchase(context)) reload(silent: true);
                },
                icon: const Icon(Icons.add_shopping_cart_outlined, size: 18),
                label: Text(tr('new_purchase')),
                style: TextButton.styleFrom(foregroundColor: kPurchasesColor),
              ),
          ],
        ),
        const SizedBox(height: 6),
        if (meta != null && !meta.ownOnly && meta.assignees.isNotEmpty) ...[_assigneeTabs(meta), const SizedBox(height: 8)],
        Expanded(child: _body()),
      ],
    );
  }

  bool _inTab(PurchaseRequest c, String? tab) => tab == null || (c.assignedToUser ?? '') == tab;

  /// تبويبات: الكل، ثم كل مكلّف، ثم بدون مكلّف، مع العدد (طلب خالد 2026-12-30).
  Widget _assigneeTabs(PurchasesMeta meta) {
    final all = _columns.values.expand((c) => c).toList();
    final tabs = <(String?, String)>[(null, tr('all')), for (final a in meta.assignees) (a.id, a.label), ('', tr('unassigned'))];
    // الاسم الأول والأخير يكفيان، وتبقى التبويبات الأربعة ظاهرة كلها على الجوال.
    String short(String name) {
      final w = name.trim().split(RegExp(r'\s+'));
      return w.length > 2 ? '${w.first} ${w.last}' : name;
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: AppColors.divider, borderRadius: BorderRadius.circular(12)),
      child: Row(
        children: [
          for (final (id, label) in tabs)
            Expanded(
              child: Semantics(
                button: true,
                selected: _assignee == id,
                child: InkWell(
                  borderRadius: BorderRadius.circular(9),
                  onTap: () => setState(() => _assignee = id),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                    decoration: BoxDecoration(color: _assignee == id ? AppColors.surface : Colors.transparent, borderRadius: BorderRadius.circular(9)),
                    child: Column(
                      children: [
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(id == null || id.isEmpty ? label : short(label), style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: _assignee == id ? kPurchasesColor : AppColors.textSecondary)),
                        ),
                        Text(pNum(all.where((c) => _inTab(c, id)).length), style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: _assignee == id ? kPurchasesColor : AppColors.textMuted)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _body() {
    if (_loading && _meta == null) return const Center(child: CircularProgressIndicator());
    if (_error != null && _meta == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.textMuted)),
            const SizedBox(height: 8),
            OutlinedButton(onPressed: reload, child: Text(tr('refresh'))),
          ],
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        // على شاشة عريضة تتسع الأعمدة الخمسة معًا، وعلى الجوال تتمرر أفقيًا.
        const minWidth = 250.0;
        final n = kBoardColumns.length;
        final fits = constraints.maxWidth >= minWidth * n + 10 * (n - 1);
        final colWidth = fits ? (constraints.maxWidth - 10 * (n - 1)) / n : minWidth;
        final columns = [
          for (final s in kBoardColumns)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 10),
              child: SizedBox(width: colWidth, child: _column(s)),
            ),
        ];
        return RefreshIndicator(
          onRefresh: reload,
          child: ListView(
            scrollDirection: Axis.horizontal,
            physics: fits ? const NeverScrollableScrollPhysics() : null,
            children: columns,
          ),
        );
      },
    );
  }

  Widget _column(String status) {
    var cards = (_columns[status] ?? const <PurchaseRequest>[]).where((c) => _inTab(c, _assignee)).toList();
    if (_awaitingInvoiceOnly) cards = cards.where((c) => _invoiceStatus[c.id] == 'missing').toList();
    final canMove = _meta?.canMove == true;
    return DragTarget<PurchaseRequest>(
      onWillAcceptWithDetails: (d) => canMove && status != kPendingColumn && d.data.boardColumn != status,
      onAcceptWithDetails: (d) => moveCard(d.data, status),
      builder: (context, candidate, _) {
        final highlight = candidate.isNotEmpty;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          decoration: BoxDecoration(
            color: highlight ? statusColor(status).withOpacity(0.08) : AppColors.divider,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: highlight ? statusColor(status) : Colors.transparent, width: 1.5),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                child: Row(
                  children: [
                    Container(width: 9, height: 9, decoration: BoxDecoration(color: statusColor(status), shape: BoxShape.circle)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        statusLabel(status),
                        maxLines: 2,
                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(8)),
                      child: Text(pNum(cards.length), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppColors.textSecondary)),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: cards.isEmpty
                    ? Center(child: Text(tr('empty_column'), style: const TextStyle(fontSize: 12, color: AppColors.textMuted)))
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
                        itemCount: cards.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (context, i) => _draggableCard(cards[i]),
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _draggableCard(PurchaseRequest card) {
    // الطلب بانتظار الاعتماد لا يُسحب: يعتمده عبدالإله أو محمد من الكرت أولًا.
    final canMove = _meta?.canMove == true && !_busy.contains(card.id) && !card.awaitingApproval;
    final canApprove = _meta?.canApprove == true && card.awaitingApproval && !_busy.contains(card.id);
    Future<void> decide(bool approve) async {
      setState(() => _busy.add(card.id));
      final done = await approveOrRejectPurchase(context, card, approve: approve, assignees: _meta?.assignees ?? const []);
      if (mounted) setState(() => _busy.remove(card.id));
      if (done) reload(silent: true);
    }
    final meta = _meta;
    final canAssign = meta != null && meta.canEdit && !meta.ownOnly && meta.assignees.isNotEmpty && card.assignedToUser == null && !card.awaitingApproval && card.status != 'verified';
    final face = PurchaseCard(
      card: card,
      busy: _busy.contains(card.id),
      invoiceStatus: _invoiceStatus[card.id],
      onTap: () => _openDetails(card),
      onMoveMenu: canMove ? () => _showMoveMenu(card) : null,
      onApprove: canApprove ? () => decide(true) : null,
      onReject: canApprove ? () => decide(false) : null,
      onAssign: canAssign
          ? () async {
              if (await pickPurchaseAssignee(context, card, meta)) reload(silent: true);
            }
          : null,
    );
    if (!canMove) return face;
    final feedback = Material(
      color: Colors.transparent,
      child: Directionality(
        textDirection: PurchasesLang.direction,
        child: SizedBox(width: 250, child: Opacity(opacity: 0.92, child: PurchaseCard(card: card, elevated: true, invoiceStatus: _invoiceStatus[card.id]))),
      ),
    );
    final dimmed = Opacity(opacity: 0.35, child: face);
    // الإفلات فوق كرت = وضعه قبله (ترتيب داخل العمود أو نقل لعمود آخر في مكان محدد).
    final target = DragTarget<PurchaseRequest>(
      onWillAcceptWithDetails: (d) => d.data.id != card.id,
      onAcceptWithDetails: (d) => moveCard(d.data, card.status, beforeId: card.id),
      builder: (context, candidate, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (candidate.isNotEmpty)
            Container(height: 4, margin: const EdgeInsets.only(bottom: 6), decoration: BoxDecoration(color: kPurchasesColor, borderRadius: BorderRadius.circular(2))),
          face,
        ],
      ),
    );
    if (kIsWeb) {
      return Draggable<PurchaseRequest>(data: card, feedback: feedback, childWhenDragging: dimmed, child: target);
    }
    return LongPressDraggable<PurchaseRequest>(data: card, feedback: feedback, childWhenDragging: dimmed, child: target);
  }

  /// بديل السحب: قائمة «نقل إلى…» (مفيدة على الجوال والشاشات الصغيرة).
  Future<void> _showMoveMenu(PurchaseRequest card) async {
    final meta = _meta;
    if (meta == null) return;
    final to = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: PurchasesLang.direction,
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(title: Text(tr('move_to'), style: const TextStyle(fontWeight: FontWeight.bold))),
              for (final s in kPurchaseStatuses)
                if (s != card.status && (kPurchaseStatuses.indexOf(s) > kPurchaseStatuses.indexOf(card.status) || meta.canManage))
                  ListTile(
                    leading: Icon(Icons.circle, size: 12, color: statusColor(s)),
                    title: Text(statusLabel(s)),
                    onTap: () => Navigator.of(ctx).pop(s),
                  ),
              if (card.status == 'verified' && card.result == 'rejected' && meta.canManage)
                ListTile(
                  leading: const Icon(Icons.replay, color: kPurchasesColor),
                  title: Text(tr('reopen')),
                  onTap: () => Navigator.of(ctx).pop('requested'),
                ),
            ],
          ),
        ),
      ),
    );
    if (to != null) await moveCard(card, to);
  }
}

/// كرت طلب المشتريات (يشبه الصور المرجعية: عنوان، وصف مختصر، شارات ملوّنة، تاريخ).
class PurchaseCard extends StatelessWidget {
  final PurchaseRequest card;
  final bool busy;
  final bool elevated;
  final VoidCallback? onTap;
  final VoidCallback? onMoveMenu;
  /// حالة الفاتورة: missing (غامق) | review | approved | null (لا تنطبق).
  final String? invoiceStatus;
  /// زرّا الاعتماد والرفض على الكرت (للمعتمدين فقط، والطلب بانتظار الاعتماد).
  final VoidCallback? onApprove;
  final VoidCallback? onReject;
  /// تكليف مهند أو أحمد من الكرت مباشرة، لو الطلب بلا مكلّف.
  final VoidCallback? onAssign;

  const PurchaseCard({super.key, required this.card, this.busy = false, this.elevated = false, this.onTap, this.onMoveMenu, this.invoiceStatus, this.onApprove, this.onReject, this.onAssign});

  @override
  Widget build(BuildContext context) {
    final thumb = card.photoUrls.isNotEmpty ? card.photoUrls.first : null;
    // متأخر أكثر من ٣ أيام في نفس العمود: الكرت كله أحمر (طلب 2026-12-13).
    final delayed = card.isDelayed;
    final dark = invoiceStatus == 'missing';
    final titleColor = dark ? Colors.white : AppColors.textPrimary;
    final subColor = dark ? const Color(0xFFCBD2DC) : AppColors.textSecondary;
    final mutedColor = dark ? const Color(0xFFAEB6C2) : AppColors.textMuted;
    final red = dark ? kNoInvoiceRed : kDelayedRed;
    return Material(
      color: dark ? kNoInvoiceBg : (delayed ? kDelayedBg : AppColors.surface),
      elevation: elevated ? 6 : 0,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: delayed ? red : (dark ? kNoInvoiceBg : (card.isUrgent ? const Color(0xFFE5A3A3) : AppColors.border)),
              width: delayed ? (dark ? 2.2 : 1.6) : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (thumb != null) ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.network(thumb, width: 48, height: 48, fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => Container(width: 48, height: 48, color: AppColors.divider, child: const Icon(Icons.image_not_supported_outlined, size: 18, color: AppColors.textFaint))),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(card.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: titleColor)),
                        const SizedBox(height: 2),
                        Text(card.description, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: subColor)),
                      ],
                    ),
                  ),
                  if (busy)
                    const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  else if (onMoveMenu != null)
                    InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: onMoveMenu,
                      child: Padding(padding: const EdgeInsets.all(2), child: Icon(Icons.more_vert, size: 18, color: mutedColor)),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  if (card.awaitingApproval) _Tag(text: tr('awaiting_approval'), color: kPendingColor, icon: Icons.hourglass_top),
                  if (card.approvedByName != null && card.status == 'requested')
                    _Tag(text: '${tr('pr_approved_by')} ${card.approvedByName}', color: AppColors.successText, icon: Icons.verified_outlined),
                  if (dark) _Tag(text: tr('invoice_missing'), color: const Color(0xFFFFD27A), icon: Icons.receipt_long_outlined, onDark: true),
                  if (invoiceStatus == 'review') _Tag(text: tr('invoice_review'), color: const Color(0xFFB45309), icon: Icons.receipt_long_outlined),
                  if (delayed) _Tag(text: delayedLabel(card.daysInColumn), color: red, icon: Icons.schedule, onDark: dark),
                  _Tag(text: '${pQty(card.quantity)} ${card.unit}', color: AppColors.textSecondary, onDark: dark),
                  if (card.isUrgent) _Tag(text: tr('urgent'), color: const Color(0xFFC62828), onDark: dark),
                  if (card.status == 'verified' && card.result != null)
                    _Tag(text: tr(card.result!), color: card.result == 'passed' ? AppColors.successText : const Color(0xFFC62828), onDark: dark),
                  if (card.overdue) _Tag(text: tr('overdue'), color: const Color(0xFFB45309), onDark: dark),
                  if (card.supplierName != null && card.status != 'requested') _Tag(text: card.supplierName!, color: const Color(0xFF1D5FA8), onDark: dark),
                  if (card.assignedToName != null) _Tag(text: card.assignedToName!, color: const Color(0xFF1D5FA8), icon: Icons.person_outline, onDark: dark),
                  if (card.workOrderId != null) _Tag(text: _workOrderTag(card), color: AppColors.maintenance, icon: Icons.build_outlined, onDark: dark),
                  if (card.cost != null) _Tag(text: pMoney(card.cost!), color: kPurchasesColor, onDark: dark),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(Icons.calendar_today_outlined, size: 13, color: mutedColor),
                  const SizedBox(width: 4),
                  Text(pDate(card.createdAt), style: TextStyle(fontSize: 11.5, color: mutedColor)),
                  if (card.equipmentName != null) ...[
                    const SizedBox(width: 10),
                    Icon(Icons.precision_manufacturing_outlined, size: 13, color: mutedColor),
                    const SizedBox(width: 4),
                    Expanded(child: Text(card.equipmentName!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: mutedColor))),
                  ],
                ],
              ),
              if (onAssign != null)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    onPressed: onAssign,
                    style: TextButton.styleFrom(foregroundColor: dark ? Colors.white : kPurchasesColor, padding: const EdgeInsets.symmetric(horizontal: 4)),
                    icon: const Icon(Icons.person_add_alt, size: 16),
                    label: Text(tr('assign')),
                  ),
                ),
              if (onApprove != null || onReject != null) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    if (onApprove != null)
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: onApprove,
                          style: FilledButton.styleFrom(backgroundColor: AppColors.successText, visualDensity: VisualDensity.compact),
                          icon: const Icon(Icons.check, size: 16),
                          label: Text(tr('pr_approve')),
                        ),
                      ),
                    const SizedBox(width: 8),
                    if (onReject != null)
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: onReject,
                          style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFFC62828), visualDensity: VisualDensity.compact),
                          icon: const Icon(Icons.close, size: 16),
                          label: Text(tr('pr_reject')),
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// «#رقم — بداية الوصف»: الرقم وحده لا يعرّف المهمة.
String _workOrderTag(PurchaseRequest c) {
  final d = (c.workOrderDescription ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
  final short = d.characters.length > 30 ? '${d.characters.take(30)}…' : d;
  return '#${pNum(c.workOrderId!)}${short.isEmpty ? '' : ' — $short'}';
}

class _Tag extends StatelessWidget {
  final String text;
  final Color color;
  final IconData? icon;
  /// على خلفية الكرت الغامق: لون فاتح للنص وخلفية أوضح.
  final bool onDark;
  const _Tag({required this.text, required this.color, this.icon, this.onDark = false});

  @override
  Widget build(BuildContext context) {
    final color = onDark ? Color.lerp(this.color, Colors.white, 0.55)! : this.color;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: color.withOpacity(onDark ? 0.18 : 0.10), borderRadius: BorderRadius.circular(8)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 12, color: color), const SizedBox(width: 3)],
          Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: color))),
        ],
      ),
    );
  }
}
