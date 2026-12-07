import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../theme/app_theme.dart';
import 'reference_service.dart';

class RefLangButton extends StatelessWidget {
  const RefLangButton({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
        valueListenable: refLang,
        builder: (context, lang, _) => TextButton(
          onPressed: () => refLang.value = lang == 'ar' ? 'en' : 'ar',
          child: Text(lang == 'ar' ? 'English' : 'عربي', style: const TextStyle(fontWeight: FontWeight.bold)),
        ),
      );
}

class RefSearchField extends StatelessWidget {
  final String hint;
  final ValueChanged<String> onChanged;
  const RefSearchField({super.key, required this.hint, required this.onChanged});

  @override
  Widget build(BuildContext context) => TextField(
        onChanged: onChanged,
        decoration: InputDecoration(
          hintText: hint,
          prefixIcon: const Icon(Icons.search),
          isDense: true,
          filled: true,
          fillColor: AppColors.surface,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: AppColors.border)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: AppColors.border)),
        ),
      );
}

/// يوزّع البطاقات على أعمدة حسب عرض الشاشة (عمود واحد في الجوال).
class RefColumns extends StatelessWidget {
  final List<Widget> children;
  const RefColumns({super.key, required this.children});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) {
          final n = (box.maxWidth / 400).floor().clamp(1, 3);
          if (n == 1) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var c = 0; c < n; c++) ...[
                if (c > 0) const SizedBox(width: 12),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (var i = c; i < children.length; i += n) children[i]])),
              ],
            ],
          );
        },
      );
}

class RefHeading extends StatelessWidget {
  final String text;
  const RefHeading(this.text, {super.key});

  @override
  Widget build(BuildContext context) =>
      Padding(padding: const EdgeInsets.only(top: 10, bottom: 8), child: Text(text, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)));
}

class RefEmpty extends StatelessWidget {
  final String text;
  const RefEmpty(this.text, {super.key});

  @override
  Widget build(BuildContext context) =>
      Padding(padding: const EdgeInsets.symmetric(vertical: 36), child: Center(child: Text(text, style: const TextStyle(color: AppColors.textMuted))));
}

class RefError extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const RefError({super.key, required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(message, textAlign: TextAlign.center),
              const SizedBox(height: 14),
              OutlinedButton(onPressed: onRetry, child: Text(tr('إعادة المحاولة', 'Try again'))),
            ],
          ),
        ),
      );
}

/// نص باتجاه محتواه: السطر العربي يبقى من اليمين حتى لو بدأ بمصطلح إنجليزي.
class RefText extends StatelessWidget {
  final String text;
  final TextStyle? style;
  const RefText(this.text, {super.key, this.style});

  @override
  Widget build(BuildContext context) => SelectableText(
        text,
        textDirection: hasArabic(text) ? TextDirection.rtl : TextDirection.ltr,
        textAlign: refLang.value == 'ar' ? TextAlign.right : TextAlign.left,
        style: style ?? const TextStyle(fontSize: 13.5, height: 1.65),
      );
}

class RefPhoto extends StatelessWidget {
  final String file;
  final double size;
  final String dept;
  final BoxFit fit;
  const RefPhoto({super.key, required this.file, required this.size, required this.dept, this.fit = BoxFit.cover});

  @override
  Widget build(BuildContext context) {
    final icon = Container(
      width: size,
      height: size,
      color: AppColors.divider,
      child: Icon(dept == 'elec' ? Icons.bolt : Icons.settings_outlined, color: AppColors.textFaint),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: file.isEmpty
          ? icon
          : Container(color: Colors.white, child: Image.network(ReferenceService.instance.fileUrl(file), width: size, height: size, fit: fit, errorBuilder: (_, __, ___) => icon)),
    );
  }
}

/// مصدر صورة القطعة: مطابقة للرقم، أو من نفس السلسلة، أو شكل عام للنوع.
class RefPhotoKind extends StatelessWidget {
  final String kind;
  const RefPhotoKind(this.kind, {super.key});

  @override
  Widget build(BuildContext context) {
    final color = kind == 'exact' ? AppColors.successText : kind == 'series' ? AppColors.maintenance : kind == 'manual' ? AppColors.inventory : AppColors.warningText;
    final text = kind == 'exact' ? tr('صورة مطابقة', 'Exact photo') : kind == 'series' ? tr('من نفس السلسلة', 'Same series') : kind == 'manual' ? tr('من دليل الماكينة', 'From the manual') : tr('صورة توضيحية للنوع', 'General picture');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(4)),
      child: Text(text, textAlign: TextAlign.center, style: TextStyle(fontSize: 10.5, color: color, fontWeight: FontWeight.bold)),
    );
  }
}

/// مصدر خطوات التركيب: قيم من دليل الماكينة، أو طريقة عامة للنوع، أو كتبها الفريق.
class RefInfoSource extends StatelessWidget {
  final String src;
  const RefInfoSource(this.src, {super.key});

  @override
  Widget build(BuildContext context) {
    final color = src == 'manual' ? AppColors.inventory : src == 'own' ? AppColors.successText : AppColors.warningText;
    final text = src == 'manual' ? tr('مع قيم من دليل الماكينة', 'With values from the machine manual') : src == 'own' ? tr('كتبها فريق الصيانة', 'Written by the maintenance team') : tr('طريقة عامة لهذا النوع من القطع', 'General method for this type of part');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(4)),
      child: Text(text, style: TextStyle(fontSize: 11.5, color: color, fontWeight: FontWeight.bold)),
    );
  }
}

/// خطوات مرقمة: كل سطر يبدأ برقم يُعرض كبند مستقل.
class RefSteps extends StatelessWidget {
  final String text;
  const RefSteps(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    final lines = text.split('\n').where((l) => l.trim().isNotEmpty).toList();
    final ar = hasArabic(text);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final l in lines)
          Builder(builder: (context) {
            final m = RegExp(r'^\s*(\d+)[.)]\s+(.*)$').firstMatch(l);
            if (m == null) return Padding(padding: const EdgeInsets.only(bottom: 4), child: RefText(iso(parenEn(l, ar: ar))));
            return Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 24,
                    height: 24,
                    margin: const EdgeInsetsDirectional.only(end: 8, top: 2),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: AppColors.maintenance.withValues(alpha: 0.12), shape: BoxShape.circle),
                    child: Text(m.group(1)!, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppColors.maintenance)),
                  ),
                  Expanded(child: RefText(iso(parenEn(m.group(2)!, ar: ar)))),
                ],
              ),
            );
          }),
      ],
    );
  }
}

bool refHasInfo(RefRow p) => '${p['fit_ar'] ?? ''}'.isNotEmpty || '${p['fit_en'] ?? ''}'.isNotEmpty;

void showRefPart(BuildContext context, RefRow part) {
  String v(String k) => '${part[k] ?? ''}';
  // Steps are read raw: numbering is matched before the text is prepared for mixed directions.
  String raw(String f) => v('${f}_${refLang.value}').isNotEmpty ? v('${f}_${refLang.value}') : v('${f}_${refLang.value == 'ar' ? 'en' : 'ar'}');
  final use = iso(parenEn(pickRaw(part, 'use'))), fit = raw('fit'), spec = pick(part, 'spec');
  Widget head(String t) => Padding(padding: const EdgeInsets.only(top: 14, bottom: 6), child: Text(t, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)));
  showDialog<void>(
    context: context,
    builder: (context) => Directionality(
      textDirection: refLang.value == 'ar' ? TextDirection.rtl : TextDirection.ltr,
      child: Dialog(
        clipBehavior: Clip.antiAlias,
        insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (v('photo').isNotEmpty) ...[
                  SizedBox(
                    height: 260,
                    width: double.infinity,
                    child: ColoredBox(
                      color: Colors.white,
                      child: InteractiveViewer(child: Image.network(ReferenceService.instance.fileUrl(v('photo')), fit: BoxFit.contain, errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined, color: AppColors.textFaint))),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                Text(pick(part, 'name'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
                if (v('part_no').isNotEmpty || v('pos').isNotEmpty || v('maker').isNotEmpty)
                  SelectableText([v('part_no'), v('pos'), v('maker')].where((e) => e.isNotEmpty).join('   |   '), textDirection: TextDirection.ltr, style: const TextStyle(color: AppColors.maintenance, fontWeight: FontWeight.w600)),
                if (spec.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: RefText(spec, style: const TextStyle(fontSize: 13, height: 1.6, color: AppColors.textSecondary))),
                if (v('photo').isNotEmpty && v('photo_kind').isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [RefPhotoKind(v('photo_kind')), Text(v('photo_src'), textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted))]),
                ],
                if (use.isNotEmpty) ...[const Divider(height: 24, color: AppColors.border), head(tr('ما هي القطعة ووظيفتها', 'What it is and what it does')), RefText(use)],
                if (fit.isNotEmpty) ...[
                  const Divider(height: 24, color: AppColors.border),
                  Wrap(spacing: 10, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [Text(tr('طريقة الفك والتركيب', 'How to remove and fit it'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)), if (v('info_src').isNotEmpty) RefInfoSource(v('info_src'))]),
                  const SizedBox(height: 10),
                  RefSteps(fit),
                  Container(
                    margin: const EdgeInsets.only(top: 6),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: AppColors.warningText.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(8)),
                    child: Text(tr('قبل التنفيذ طابق الخطوات مع دليل الماكينة والملصق على القطعة نفسها. لا تعمل والماكينة مكهربة أو تحت ضغط.', 'Before acting, match these steps with the machine manual and the label on the part itself. Never work on a live or pressurised machine.'), style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                  ),
                ] else
                  Padding(padding: const EdgeInsets.only(top: 14), child: Text(tr('لم تُكتب معلومات التركيب لهذه القطعة بعد.', 'No fitting information has been written for this part yet.'), style: const TextStyle(color: AppColors.textMuted))),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 10,
                  children: [
                    if (v('link').startsWith('http')) OutlinedButton.icon(onPressed: () => launchUrl(Uri.parse(v('link')), mode: LaunchMode.externalApplication), icon: const Icon(Icons.open_in_new, size: 16), label: Text(tr('صفحة الشركة', 'Maker page'))),
                    FilledButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('إغلاق', 'Close'))),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class RefPartCard extends StatelessWidget {
  final RefRow part;
  const RefPartCard({super.key, required this.part});

  @override
  Widget build(BuildContext context) {
    String v(String k) => '${part[k] ?? ''}';
    final qty = part['qty'] as num?;
    final min = part['min_qty'] as num?;
    final low = qty != null && min != null && qty <= min;
    final spec = pick(part, 'spec');
    String fmt(num n) => n == n.roundToDouble() ? '${n.toInt()}' : '$n';
    final line = [
      if (v('maker').isNotEmpty) v('maker'),
      if (v('shelf').isNotEmpty) '${tr('التخزين', 'Storage')}: ${v('shelf')}',
      if (qty != null) '${tr('الكمية', 'Qty')}: ${fmt(qty)}${min != null ? ' / ${fmt(min)}' : ''}',
    ].join(' · ');
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => showRefPart(context, part),
        child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 92,
              child: Column(
                children: [
                  RefPhoto(file: v('photo'), size: 92, dept: v('dept'), fit: BoxFit.contain),
                  if (v('photo').isNotEmpty && v('photo_kind').isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: RefPhotoKind(v('photo_kind'))),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(pick(part, 'name'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                  if (v('part_no').isNotEmpty || v('pos').isNotEmpty)
                    SelectableText(
                      [v('part_no'), v('pos')].where((e) => e.isNotEmpty).join('   |   '),
                      textDirection: TextDirection.ltr,
                      style: const TextStyle(fontSize: 12.5, color: AppColors.maintenance, fontWeight: FontWeight.w600),
                    ),
                  if (spec.isNotEmpty) RefText(spec, style: const TextStyle(fontSize: 12.5, height: 1.55, color: AppColors.textSecondary)),
                  if (line.isNotEmpty) Text(iso(line), style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                  if (low) Text(tr('الكمية ناقصة', 'Low stock'), style: const TextStyle(fontSize: 12, color: AppColors.warningText, fontWeight: FontWeight.bold)),
                  if (refHasInfo(part))
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.build_outlined, size: 15, color: AppColors.maintenance),
                        const SizedBox(width: 4),
                        Text(tr('التفاصيل وطريقة التركيب', 'Details and how to fit'), style: const TextStyle(fontSize: 12.5, color: AppColors.maintenance, fontWeight: FontWeight.bold)),
                      ]),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}

class RefGuideCard extends StatelessWidget {
  final RefRow guide;
  const RefGuideCard({super.key, required this.guide});

  @override
  Widget build(BuildContext context) {
    final kind = '${guide['kind']}';
    final body = pickRaw(guide, 'body');
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        shape: const Border(),
        title: Text(pick(guide, 'title'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
        subtitle: Text(kindLabel(kind), style: TextStyle(fontSize: 12, color: kind == 'safety' ? AppColors.warningText : AppColors.textMuted)),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        children: [RefText(iso(parenEn(body).split('\n').map((l) => l.startsWith('- ') ? '• ${l.substring(2)}' : l).join('\n')))],
      ),
    );
  }
}

IconData docKindIcon(String k) {
  switch (k) {
    case 'manual':
      return Icons.menu_book_outlined;
    case 'diagram':
      return Icons.schema_outlined;
    case 'parts':
      return Icons.list_alt;
    case 'adjust':
      return Icons.tune;
    case 'cert':
      return Icons.verified_outlined;
    default:
      return Icons.description_outlined;
  }
}

Future<void> openRefDoc(BuildContext context, RefRow doc) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    // روابط الملفات تنتهي بعد نصف ساعة: نجددها قبل الفتح عند الحاجة.
    if (!ReferenceService.instance.ticketFresh) await ReferenceService.instance.load();
    final ok = await launchUrl(Uri.parse(ReferenceService.instance.fileUrl('${doc['file']}')), mode: LaunchMode.externalApplication);
    if (!ok) throw ReferenceException(tr('تعذّر فتح الملف.', 'Cannot open the file.'));
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('$e')));
  }
}

class RefDeptSwitch extends StatelessWidget {
  final String dept;
  final ValueChanged<String> onChanged;
  const RefDeptSwitch({super.key, required this.dept, required this.onChanged});

  @override
  Widget build(BuildContext context) => SegmentedButton<String>(
        segments: [
          ButtonSegment(value: 'elec', icon: const Icon(Icons.bolt, size: 18), label: Text(deptLabel('elec'))),
          ButtonSegment(value: 'mech', icon: const Icon(Icons.settings_outlined, size: 18), label: Text(deptLabel('mech'))),
        ],
        selected: {dept},
        onSelectionChanged: (s) => onChanged(s.first),
      );
}
