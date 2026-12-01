import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../services/api_client.dart';
import '../../theme/app_theme.dart';
import 'reference_machine_screen.dart';
import 'reference_service.dart';
import 'reference_widgets.dart';

/// المساعد: يبحث في بيانات المرجع لحظة السؤال، والجواب يُكتب على كمبيوتر المصنع نفسه.
class ReferenceAssistantScreen extends StatefulWidget {
  final ReferenceData data;
  const ReferenceAssistantScreen({super.key, required this.data});

  @override
  State<ReferenceAssistantScreen> createState() => _ReferenceAssistantScreenState();
}

class _ReferenceAssistantScreenState extends State<ReferenceAssistantScreen> {
  final _q = TextEditingController();
  int _machine = 0;
  String _text = '';
  String _state = ''; // think | wait | done | none
  String _error = '';
  List<RefRow> _sources = const [];
  http.Client? _client;

  @override
  void dispose() {
    _client?.close();
    _q.dispose();
    super.dispose();
  }

  void _stop() {
    _client?.close();
    setState(() {
      _client = null;
      _state = _text.isEmpty ? '' : 'done';
    });
  }

  String _errorText(String code) {
    switch (code) {
      case 'busy':
        return tr('المساعد مشغول الآن، أعد المحاولة بعد قليل.', 'The assistant is busy, try again shortly.');
      case 'ai_off':
        return tr('المساعد لا يكتب الآن. المراجع المطابقة أدناه.', 'The assistant is not writing right now. Matching references are below.');
      case 'login_required':
        return tr('حسابك غير مضاف إلى فريق المرجع.', 'Your account is not in the reference team.');
      default:
        return tr('تعذّر الاتصال بالمساعد، أعد المحاولة.', 'Cannot reach the assistant, try again.');
    }
  }

  Future<void> _ask() async {
    final q = _q.text.trim();
    if (q.isEmpty) return;
    FocusScope.of(context).unfocus();
    _client?.close();
    final client = http.Client();
    setState(() {
      _client = client;
      _text = '';
      _error = '';
      _sources = const [];
      _state = 'think';
    });
    bool mine() => mounted && identical(_client, client);
    try {
      final req = http.Request('POST', Uri.parse('$kReferenceBaseUrl/api/ask'))
        ..headers['Authorization'] = 'Bearer ${ApiClient.instance.token ?? ''}'
        ..headers['Content-Type'] = 'application/json'
        ..body = jsonEncode({'q': q, 'lang': refLang.value, 'machine_id': _machine});
      final res = await client.send(req).timeout(const Duration(seconds: 330));
      if (res.statusCode != 200) {
        final body = await res.stream.bytesToString();
        throw ReferenceException(res.statusCode == 401 ? 'login_required' : body);
      }
      await for (final line in res.stream.transform(utf8.decoder).transform(const LineSplitter())) {
        if (!mine()) return;
        if (line.trim().isEmpty) continue;
        final o = jsonDecode(line) as Map<String, dynamic>;
        if (o['beat'] != null) continue;
        setState(() {
          if (o['sources'] is List) _sources = (o['sources'] as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
          if (o['wait'] != null) _state = 'wait';
          if (o['start'] != null) _state = 'think';
          if (o['t'] != null) _text += '${o['t']}';
          if (o['error'] != null) _error = _errorText('${o['error']}');
          if (o['done'] == true) _state = o['none'] == true ? 'none' : 'done';
        });
      }
    } catch (e) {
      if (mine()) setState(() => _error = _errorText(e is ReferenceException ? e.message : ''));
    } finally {
      client.close();
      if (mine()) {
        setState(() {
          _client = null;
          if (_state == 'think' || _state == 'wait') _state = '';
        });
      }
    }
  }

  void _open(RefRow s) {
    for (final m in widget.data.machines) {
      if (m['id'] != s['machine_id']) continue;
      final tab = s['tab'] == 'guides' ? 1 : s['tab'] == 'docs' ? 2 : 0;
      Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => ReferenceMachineScreen(data: widget.data, machine: m, dept: '${s['dept']}', initialTab: tab)));
      return;
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
        valueListenable: refLang,
        builder: (context, lang, _) => Directionality(
          textDirection: lang == 'ar' ? TextDirection.rtl : TextDirection.ltr,
          child: Scaffold(
            appBar: AppBar(
              title: Text(tr('المساعد الذكي', 'Assistant'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
              actions: const [RefLangButton()],
            ),
            body: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 820),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
                  children: [
                    Text(tr('اسأل عن أي آلة أو قطعة أو عطل. الجواب من بيانات المرجع فقط، ولا يخرج شيء من المصنع.', 'Ask about any machine, part or fault. Answers come only from this reference and stay on site.'), style: const TextStyle(color: AppColors.textMuted, fontSize: 13)),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _q,
                      maxLength: 500,
                      minLines: 2,
                      maxLines: 5,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _ask(),
                      decoration: InputDecoration(
                        hintText: tr('مثال: ماكينة Sollas 20 لا تعمل بعد زر Start، ما السبب؟', 'Example: Sollas 20 does not run after Start, why?'),
                        filled: true,
                        fillColor: AppColors.surface,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: AppColors.border)),
                      ),
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<int>(
                            initialValue: _machine,
                            isExpanded: true,
                            decoration: const InputDecoration(isDense: true, border: OutlineInputBorder()),
                            items: [
                              DropdownMenuItem(value: 0, child: Text(tr('كل المكائن', 'All machines'))),
                              for (final m in widget.data.machines) DropdownMenuItem(value: (m['id'] as num).toInt(), child: Text(pick(m, 'name'), overflow: TextOverflow.ellipsis)),
                            ],
                            onChanged: (v) => setState(() => _machine = v ?? 0),
                          ),
                        ),
                        const SizedBox(width: 10),
                        if (_client != null)
                          OutlinedButton(onPressed: _stop, child: Text(tr('إيقاف', 'Stop')))
                        else
                          FilledButton.icon(onPressed: _ask, icon: const Icon(Icons.auto_awesome, size: 18), label: Text(tr('اسأل', 'Ask'))),
                      ],
                    ),
                    const SizedBox(height: 14),
                    if (_state == 'none') RefEmpty(tr('لم أجد شيئاً في المرجع عن هذا السؤال. جرّب اسم الآلة أو رقم القطعة.', 'Nothing in the reference matches. Try the machine name or part number.')),
                    if (_error.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(_error, style: const TextStyle(color: AppColors.warningText, fontWeight: FontWeight.bold))),
                    if (_text.isNotEmpty || _state == 'think' || _state == 'wait')
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (_text.isEmpty)
                                Row(
                                  children: [
                                    const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(
                                        _state == 'wait' ? tr('سؤال آخر قيد الإجابة، دورك بعده…', 'Another question is being answered, yours is next…') : tr('يقرأ المراجع ويكتب الجواب، قد يستغرق دقيقة…', 'Reading the references and writing, this may take a minute…'),
                                        style: const TextStyle(color: AppColors.textMuted),
                                      ),
                                    ),
                                  ],
                                )
                              else
                                RefText(iso(_text.replaceAll('**', '').replaceAll(RegExp(r'^\s*\* ', multiLine: true), '• ')), style: const TextStyle(fontSize: 14.5, height: 1.8)),
                              if (_text.isNotEmpty && _state == 'done') ...[
                                const Divider(height: 24, color: AppColors.border),
                                Text(tr('الجواب مكتوب آلياً وقد يخطئ. ارجع إلى المرجع المذكور قبل التنفيذ.', 'This answer is machine written and can be wrong. Check the cited reference before acting.'), style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                              ],
                            ],
                          ),
                        ),
                      ),
                    if (_sources.isNotEmpty) RefHeading(tr('المراجع', 'References')),
                    for (final s in _sources)
                      Card(
                        key: ValueKey('${s['type']}-${s['id']}-${s['n']}'),
                        margin: const EdgeInsets.only(bottom: 8),
                        clipBehavior: Clip.antiAlias,
                        child: ExpansionTile(
                          shape: const Border(),
                          initiallyExpanded: s['n'] == 1,
                          title: Text(iso('[${s['n']}] ${s['title']}'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                          subtitle: Text(iso('${s['label']} · ${s['machine']} · ${s['dept_label']}'), style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                          expandedCrossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if ('${s['photo'] ?? ''}'.isNotEmpty) ...[RefPhoto(file: '${s['photo']}', size: 120, dept: '${s['dept']}', fit: BoxFit.contain), const SizedBox(height: 8)],
                            if ('${s['text'] ?? ''}'.isNotEmpty) SizedBox(width: double.infinity, child: RefText(iso('${s['text']}'))),
                            const SizedBox(height: 8),
                            OutlinedButton(onPressed: () => _open(s), child: Text(tr('صفحة الآلة', 'Machine page'))),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
}
