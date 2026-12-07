import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../services/api_client.dart';
import '../../theme/app_theme.dart';
import 'reference_machine_screen.dart';
import 'reference_service.dart';
import 'reference_widgets.dart';

/// سؤال واحد وجوابه في المحادثة.
class _Turn {
  final String q;
  final String machine;
  String text = '';
  String state = 'think'; // think | wait | done | none
  String error = '';
  List<RefRow> sources = const [];
  _Turn(this.q, this.machine);
}

/// المساعد بشكل محادثة بسيطة: الأسئلة والأجوبة تحت بعضها، وخانة الكتابة في الأسفل.
/// يبحث في بيانات المرجع لحظة السؤال، والجواب يُكتب على كمبيوتر المصنع نفسه.
class ReferenceAssistantScreen extends StatefulWidget {
  final ReferenceData data;
  const ReferenceAssistantScreen({super.key, required this.data});

  @override
  State<ReferenceAssistantScreen> createState() => _ReferenceAssistantScreenState();
}

class _ReferenceAssistantScreenState extends State<ReferenceAssistantScreen> {
  final _q = TextEditingController();
  final _scroll = ScrollController();
  final List<_Turn> _turns = [];
  int _machine = 0;
  http.Client? _client;

  @override
  void dispose() {
    _client?.close();
    _q.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _toEnd() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
      });

  void _stop() {
    _client?.close();
    setState(() {
      _client = null;
      if (_turns.isNotEmpty && _turns.last.state != 'done') _turns.last.state = _turns.last.text.isEmpty ? '' : 'done';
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

  String _machineName(int id) {
    for (final m in widget.data.machines) {
      if ((m['id'] as num).toInt() == id) return pick(m, 'name');
    }
    return '';
  }

  Future<void> _ask() async {
    final q = _q.text.trim();
    if (q.isEmpty || _client != null) return;
    _client?.close();
    final client = http.Client();
    final turn = _Turn(q, _machine == 0 ? '' : _machineName(_machine));
    setState(() {
      _client = client;
      _turns.add(turn);
      _q.clear();
    });
    _toEnd();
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
          if (o['sources'] is List) turn.sources = (o['sources'] as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
          if (o['wait'] != null) turn.state = 'wait';
          if (o['start'] != null) turn.state = 'think';
          if (o['t'] != null) turn.text += '${o['t']}';
          if (o['error'] != null) turn.error = _errorText('${o['error']}');
          if (o['done'] == true) turn.state = o['none'] == true ? 'none' : 'done';
        });
        _toEnd();
      }
    } catch (e) {
      if (mine()) setState(() => turn.error = _errorText(e is ReferenceException ? e.message : ''));
    } finally {
      client.close();
      if (mine()) {
        setState(() {
          _client = null;
          if (turn.state == 'think' || turn.state == 'wait') turn.state = '';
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

  Widget _bubble({required Widget child, required bool mine}) => Align(
        alignment: mine ? AlignmentDirectional.centerStart : AlignmentDirectional.centerEnd,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: mine ? AppColors.maintenance.withValues(alpha: 0.10) : AppColors.surface,
              border: Border.all(color: mine ? AppColors.maintenance.withValues(alpha: 0.25) : AppColors.border),
              borderRadius: BorderRadius.circular(10),
            ),
            child: child,
          ),
        ),
      );

  Widget _turn(_Turn t) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _bubble(
            mine: true,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              RefText(t.q, style: const TextStyle(fontSize: 14, height: 1.6, fontWeight: FontWeight.w600)),
              if (t.machine.isNotEmpty) Text(t.machine, style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
            ]),
          ),
          _bubble(
            mine: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (t.error.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(t.error, style: const TextStyle(color: AppColors.warningText, fontWeight: FontWeight.bold))),
                if (t.state == 'none')
                  Text(tr('لم أجد شيئاً في المرجع عن هذا السؤال. جرّب اسم الآلة أو رقم القطعة.', 'Nothing in the reference matches. Try the machine name or part number.'), style: const TextStyle(color: AppColors.textMuted))
                else if (t.text.isEmpty && (t.state == 'think' || t.state == 'wait'))
                  Row(children: [
                    const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                    const SizedBox(width: 10),
                    Expanded(child: Text(t.state == 'wait' ? tr('سؤال آخر قيد الإجابة، دورك بعده…', 'Another question is being answered, yours is next…') : tr('يقرأ المراجع ويكتب الجواب، قد يستغرق دقيقة…', 'Reading the references and writing, this may take a minute…'), style: const TextStyle(color: AppColors.textMuted))),
                  ])
                else if (t.text.isNotEmpty)
                  RefText(iso(parenEn(t.text.replaceAll('**', '').replaceAll(RegExp(r'^\s*\* ', multiLine: true), '• '))), style: const TextStyle(fontSize: 14.5, height: 1.8)),
                if (t.text.isNotEmpty && t.state == 'done')
                  Padding(padding: const EdgeInsets.only(top: 8), child: Text(tr('الجواب مكتوب آلياً وقد يخطئ. ارجع إلى المرجع المذكور قبل التنفيذ.', 'This answer is machine written and can be wrong. Check the cited reference before acting.'), style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted))),
                if (t.sources.isNotEmpty)
                  Theme(
                    data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                    child: ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      childrenPadding: EdgeInsets.zero,
                      title: Text('${tr('المراجع', 'References')} (${t.sources.length})', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: AppColors.maintenance)),
                      children: [
                        for (final s in t.sources)
                          ListTile(
                            key: ValueKey('${s['type']}-${s['id']}-${s['n']}'),
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(iso('[${s['n']}] ${s['title']}'), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                            subtitle: Text(iso('${s['label']} · ${s['machine']} · ${s['dept_label']}'), style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
                            trailing: const Icon(Icons.chevron_right, size: 18),
                            onTap: () => _open(s),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      );

  Widget _composer() => Material(
        color: AppColors.surface,
        elevation: 6,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 820),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<int>(
                      initialValue: _machine,
                      isExpanded: true,
                      decoration: InputDecoration(isDense: true, labelText: tr('الآلة', 'Machine'), border: const OutlineInputBorder()),
                      items: [
                        DropdownMenuItem(value: 0, child: Text(tr('كل المكائن', 'All machines'))),
                        for (final m in widget.data.machines) DropdownMenuItem(value: (m['id'] as num).toInt(), child: Text(pick(m, 'name'), overflow: TextOverflow.ellipsis)),
                      ],
                      onChanged: (v) => setState(() => _machine = v ?? 0),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _q,
                            maxLength: 500,
                            minLines: 1,
                            maxLines: 4,
                            textInputAction: TextInputAction.send,
                            onSubmitted: (_) => _ask(),
                            decoration: InputDecoration(
                              hintText: tr('اكتب سؤالك هنا…', 'Type your question…'),
                              counterText: '',
                              isDense: true,
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (_client != null)
                          OutlinedButton(onPressed: _stop, child: Text(tr('إيقاف', 'Stop')))
                        else
                          FilledButton(onPressed: _ask, child: Text(tr('إرسال', 'Send'))),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
        valueListenable: refLang,
        builder: (context, lang, _) => Directionality(
          textDirection: lang == 'ar' ? TextDirection.rtl : TextDirection.ltr,
          child: Scaffold(
            appBar: AppBar(
              title: Text(tr('المساعد', 'Assistant'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
              actions: [
                if (_turns.isNotEmpty && _client == null) IconButton(tooltip: tr('محادثة جديدة', 'New conversation'), icon: const Icon(Icons.delete_sweep_outlined), onPressed: () => setState(_turns.clear)),
                const RefLangButton(),
              ],
            ),
            body: Column(
              children: [
                Expanded(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 820),
                      child: _turns.isEmpty
                          ? ListView(
                              padding: const EdgeInsets.all(20),
                              children: [
                                const SizedBox(height: 30),
                                const Icon(Icons.forum_outlined, size: 44, color: AppColors.textFaint),
                                const SizedBox(height: 12),
                                Text(tr('اسأل عن أي آلة أو قطعة أو عطل، أو عن طريقة تركيب قطعة.', 'Ask about any machine, part or fault, or how to fit a part.'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                                const SizedBox(height: 6),
                                Text(tr('الجواب من بيانات المرجع فقط، ولا يخرج شيء من المصنع.', 'Answers come only from this reference and stay on site.'), textAlign: TextAlign.center, style: const TextStyle(color: AppColors.textMuted, fontSize: 13)),
                                const SizedBox(height: 16),
                                Text(tr('مثال: كيف أركّب Crimping head في Coven LA1؟', 'Example: how do I fit the crimping head on Coven LA1?'), textAlign: TextAlign.center, style: const TextStyle(color: AppColors.textMuted, fontSize: 13)),
                              ],
                            )
                          : ListView(
                              controller: _scroll,
                              padding: const EdgeInsets.fromLTRB(14, 14, 14, 20),
                              children: [for (final t in _turns) _turn(t)],
                            ),
                    ),
                  ),
                ),
                _composer(),
              ],
            ),
          ),
        ),
      );
}
