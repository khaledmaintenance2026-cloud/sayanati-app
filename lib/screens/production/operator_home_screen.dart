import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/auth_service.dart';
import 'production_incidents_screen.dart';

/// الشاشة الرئيسية لـ«مشغّل ماكينة»: بلاغاته فقط، ورفع بلاغ جديد
/// (بمسح ملصق الماكينة أو من القائمة). المصنع من حسابه.
class OperatorHomeScreen extends StatelessWidget {
  const OperatorHomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthService>().currentUser;
    return ProductionIncidentsScreen(
      facility: user?.productionFacility ?? 'مصنع الرجال',
      operatorMode: true,
    );
  }
}
