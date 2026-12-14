import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/production.dart';
import '../../models/safety_permit.dart';
import '../../services/app_state.dart';
import '../../services/auth_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../general/general_report_screen.dart';
import '../notifications/notifications_screen.dart';
import '../safety/safety_permit_request_screen.dart';
import '../purchases/purchases_board.dart' show PurchasesBoardScreen, kPurchasesColor;
import '../purchases/purchases_service.dart' show PurchasesService;

/// قسم «المستودع العام» (طلب المالك 2026-11-24) — الشاشة الرئيسية لدور «قسم عام»
/// (موظفو المستودعات والمكاتب الإدارية) بدل شاشة البلاغ الوحيدة سابقًا. فيها طلبان:
///
/// • طلب تصريح عمل: نفس شاشة/عملية طلب التصريح في السلامة (SafetyPermitRequestScreen)
///   والموقع معبّأ مسبقًا «المستودع العام — <موقع الموظف>»، ويعتمده قسم السلامة كالمعتاد.
/// • طلب صيانة / بلاغ عطل: نفس نموذج البلاغ السابق (GeneralReportScreen) ويصل لقسم
///   الصيانة (البلاغات الواردة + واتساب) كالمعتاد.
///
/// وتحتهما «طلباتي»: تصاريح الموظف وبلاغاته مع حالتها. السيرفر يُرجع لهذا الدور طلباته هو
/// فقط (GET /safety-permits وGET /production/incidents).
class WarehouseHomeScreen extends StatefulWidget {
  const WarehouseHomeScreen({super.key});

  @override
  State<WarehouseHomeScreen> createState() => _WarehouseHomeScreenState();
}

class _WarehouseHomeScreenState extends State<WarehouseHomeScreen> {
  @override
  void initState() {
    super.initState();
    Future.microtask(_refresh);
  }

  Future<void> _refresh() async {
    PurchasesService.instance.ensureAccess(force: true);
    final state = context.read<AppState>();
    await Future.wait([state.reloadPermits(), state.reloadIncidents()]);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final auth = context.watch<AuthService>();
    final user = auth.currentUser;
    final location = user?.generalFacility;
    final myPermits = state.permits;
    final myIncidents = state.incidents;

    return Scaffold(
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            children: [
              Row(
                children: [
                  _SquareIconButton(
                    icon: Icons.logout,
                    onTap: () => auth.signOut(),
                  ),
                  const SizedBox(width: 8),
                  _SquareIconButton(
                    icon: Icons.notifications_outlined,
                    badge: state.unreadNotificationsCount,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const NotificationsScreen()),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        const Text('مرحباً بك', style: TextStyle(fontSize: 13, color: AppColors.textMuted)),
                        Text(
                          user?.name ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: AppColors.inventory.withOpacity(0.14),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.warehouse_outlined, color: AppColors.inventory),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('المستودع العام', style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
                        Text(
                          location ?? 'لم يُحدَّد موقعك بعد — راجع مدير النظام',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: location != null ? AppColors.textMuted : AppColors.warningText,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              _ActionCard(
                icon: Icons.verified_user_outlined,
                color: AppColors.safety,
                iconColor: AppColors.safetyText,
                title: 'طلب تصريح عمل',
                subtitle: 'لحام، ارتفاعات، أماكن مغلقة... يعتمده قسم السلامة',
                onTap: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => SafetyPermitRequestScreen(
                      initialSite: 'المستودع العام',
                      // «المستودع العام» هو الموقع الافتراضي أصلًا، فلا نكرره كتفصيل.
                      initialDetail: location == 'المستودع العام' ? null : location,
                    )),
                  );
                  if (mounted) _refresh();
                },
              ),
              const SizedBox(height: 12),
              _ActionCard(
                icon: Icons.build_outlined,
                color: AppColors.maintenance,
                title: 'طلب صيانة / بلاغ عطل',
                subtitle: 'يصل فورًا لفريق الصيانة',
                onTap: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const GeneralReportScreen()),
                  );
                  if (mounted) _refresh();
                },
              ),
              // المشتريات (طلب 2026-12-13): لقسم المشتريات فقط (مهند، أحمد السراجي) حتى لو كان
              // دور حسابه «عام» — السيرفر يحدد من يراها (إعداد purchasing_user_ids).
              ValueListenableBuilder(
                valueListenable: PurchasesService.instance.access,
                builder: (context, meta, _) => meta == null
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: _ActionCard(
                          icon: Icons.shopping_cart_outlined,
                          color: kPurchasesColor,
                          title: 'المشتريات',
                          subtitle: 'لوحة طلبات شراء القطع — Purchases board',
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(builder: (_) => const PurchasesBoardScreen()),
                          ),
                        ),
                      ),
              ),
              const SizedBox(height: 24),
              const Text('طلباتي', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.textSecondary)),
              const SizedBox(height: 10),
              if (state.permitsError != null || state.incidentsError != null) ...[
                InfoNote(
                  text: state.permitsError ?? state.incidentsError!,
                  color: const Color(0xFFB3261E),
                  icon: Icons.error_outline,
                ),
                const SizedBox(height: 10),
              ],
              if (myPermits.isEmpty && myIncidents.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(
                    child: Text('لا توجد طلبات بعد', style: TextStyle(color: AppColors.textMuted)),
                  ),
                ),
              ..._mergedRequests(myPermits, myIncidents),
            ],
          ),
        ),
      ),
    );
  }

  /// تصاريح وبلاغات الموظف في قائمة واحدة، الأحدث أولًا.
  List<Widget> _mergedRequests(List<SafetyPermit> permits, List<Incident> incidents) {
    final items = <(DateTime, Widget)>[
      for (final p in permits) (p.requestedAt, _PermitTile(permit: p)),
      for (final i in incidents) (i.reportedAt, _IncidentTile(incident: i)),
    ]..sort((a, b) => b.$1.compareTo(a.$1));
    final out = <Widget>[];
    for (final item in items) {
      out
        ..add(item.$2)
        ..add(const SizedBox(height: 10));
    }
    return out;
  }
}

String _fmtDate(DateTime dt) {
  final l = dt.toLocal();
  final d = l.day.toString().padLeft(2, '0');
  final m = l.month.toString().padLeft(2, '0');
  final h = l.hour.toString().padLeft(2, '0');
  final mi = l.minute.toString().padLeft(2, '0');
  return '$d/$m/${l.year} — $h:$mi';
}

class _PermitTile extends StatelessWidget {
  final SafetyPermit permit;
  const _PermitTile({required this.permit});

  @override
  Widget build(BuildContext context) {
    final (label, fg, bg) = switch (permit.status) {
      PermitStatus.approved => ('معتمد', AppColors.successText, AppColors.successBg),
      PermitStatus.rejected => ('مرفوض', const Color(0xFFB3261E), const Color(0x1FB3261E)),
      PermitStatus.pending => ('بانتظار السلامة', AppColors.warningText, AppColors.warningBg),
    };
    return _RequestTile(
      icon: Icons.verified_user_outlined,
      iconColor: AppColors.safetyText,
      kind: 'طلب تصريح عمل',
      description: permit.description,
      meta: '${permit.operationTypesLabel} · ${_fmtDate(permit.requestedAt)}',
      extra: permit.status == PermitStatus.rejected && (permit.rejectionReason ?? '').isNotEmpty
          ? 'سبب الرفض: ${permit.rejectionReason}'
          : null,
      status: StatusPill(label: label, color: fg, background: bg),
    );
  }
}

class _IncidentTile extends StatelessWidget {
  final Incident incident;
  const _IncidentTile({required this.incident});

  @override
  Widget build(BuildContext context) {
    final (label, fg, bg) = switch (incident.status) {
      'linked' => ('قيد التنفيذ', AppColors.maintenance, const Color(0x1F2B3487)),
      'closed' => ('تم الإصلاح', AppColors.successText, AppColors.successBg),
      _ => ('بانتظار الصيانة', AppColors.warningText, AppColors.warningBg),
    };
    final severity = incident.severityLabel;
    return _RequestTile(
      icon: Icons.build_outlined,
      iconColor: AppColors.maintenance,
      kind: 'طلب صيانة / بلاغ عطل',
      description: incident.description,
      meta: '${severity != null ? '$severity · ' : ''}${_fmtDate(incident.reportedAt)}',
      status: StatusPill(label: label, color: fg, background: bg),
    );
  }
}

class _RequestTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String kind;
  final String description;
  final String meta;
  final String? extra;
  final Widget status;

  const _RequestTile({
    required this.icon,
    required this.iconColor,
    required this.kind,
    required this.description,
    required this.meta,
    this.extra,
    required this.status,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: iconColor),
              const SizedBox(width: 6),
              Expanded(
                child: Text(kind, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.textSecondary)),
              ),
              status,
            ],
          ),
          const SizedBox(height: 8),
          Text(description, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text(meta, style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
          if (extra != null) ...[
            const SizedBox(height: 4),
            Text(extra!, style: const TextStyle(fontSize: 12, color: Color(0xFFB3261E))),
          ],
        ],
      ),
    );
  }
}

class _ActionCard extends StatelessWidget {
  final IconData icon;
  final Color color;
  final Color? iconColor;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _ActionCard({
    required this.icon,
    required this.color,
    this.iconColor,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: AppColors.surface,
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(18),
          boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 8, offset: const Offset(0, 2))],
        ),
        child: Row(
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(color: color.withOpacity(0.14), borderRadius: BorderRadius.circular(14)),
              child: Icon(icon, color: iconColor ?? color, size: 26),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 3),
                  Text(subtitle, style: const TextStyle(fontSize: 13, color: AppColors.textMuted)),
                ],
              ),
            ),
            const Icon(Icons.chevron_left, color: AppColors.textFaint),
          ],
        ),
      ),
    );
  }
}

class _SquareIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final int badge;

  const _SquareIconButton({required this.icon, required this.onTap, this.badge = 0});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: AppColors.surface,
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Center(child: Icon(icon, size: 19, color: AppColors.textSecondary)),
            if (badge > 0)
              Positioned(
                top: -2,
                right: -2,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                  decoration: BoxDecoration(color: const Color(0xFFB3261E), borderRadius: BorderRadius.circular(8)),
                  constraints: const BoxConstraints(minWidth: 16),
                  child: Text(
                    badge > 9 ? '٩+' : '$badge',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 9.5, color: Colors.white, fontWeight: FontWeight.bold),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
