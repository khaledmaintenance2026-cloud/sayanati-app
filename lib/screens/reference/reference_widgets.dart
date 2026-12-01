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
  const RefPhoto({super.key, required this.file, required this.size, required this.dept});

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
          : Image.network(ReferenceService.instance.fileUrl(file), width: size, height: size, fit: BoxFit.cover, errorBuilder: (_, __, ___) => icon),
    );
  }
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
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (v('photo').isNotEmpty) ...[RefPhoto(file: v('photo'), size: 52, dept: v('dept')), const SizedBox(width: 10)],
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
                ],
              ),
            ),
          ],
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
    final body = pick(guide, 'body');
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        shape: const Border(),
        title: Text(pick(guide, 'title'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
        subtitle: Text(kindLabel(kind), style: TextStyle(fontSize: 12, color: kind == 'safety' ? AppColors.warningText : AppColors.textMuted)),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        children: [RefText(body.split('\n').map((l) => l.startsWith('- ') ? '• ${l.substring(2)}' : l).join('\n'))],
      ),
    );
  }
}

class RefDocTile extends StatelessWidget {
  final RefRow doc;
  const RefDocTile({super.key, required this.doc});

  Future<void> _open(BuildContext context) async {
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

  @override
  Widget build(BuildContext context) {
    final name = '${doc['filename'] ?? ''}';
    final ext = name.contains('.') ? name.split('.').last.toUpperCase() : '';
    final size = (doc['size'] as num?) ?? 0;
    final lang = doc['lang'] == 'ar' ? tr('عربي', 'Arabic') : doc['lang'] == 'en' ? tr('إنجليزي', 'English') : '';
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        onTap: () => _open(context),
        leading: Container(
          width: 46,
          padding: const EdgeInsets.symmetric(vertical: 8),
          alignment: Alignment.center,
          decoration: BoxDecoration(border: Border.all(color: AppColors.maintenance, width: 1.5), borderRadius: BorderRadius.circular(6)),
          child: Text(ext.length > 4 ? ext.substring(0, 4) : ext, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
        ),
        title: Text(pick(doc, 'title'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
        subtitle: Text([if (lang.isNotEmpty) lang, '${(size / 1e6).toStringAsFixed(1)} MB'].join(' · '), style: const TextStyle(fontSize: 12)),
        trailing: const Icon(Icons.open_in_new, size: 18, color: AppColors.textFaint),
      ),
    );
  }
}
