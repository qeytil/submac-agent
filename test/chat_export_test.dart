import 'package:flutter_test/flutter_test.dart';

import 'package:agent/models.dart';
import 'package:agent/services/chat_export.dart';

ChatMessage _msg(String role, String content, {String? error, bool stopped = false, List<Attachment>? attachments}) {
  final m = ChatMessage(id: 'm${role.hashCode}${content.hashCode}', role: role, content: content)
    ..stopped = stopped
    ..attachments = attachments ?? [];
  if (error != null) m.error = error;
  return m;
}

void main() {
  test('a full chat becomes a readable transcript with You and the bot', () {
    final md = ChatExport.markdown('Trip plan', 'Nova', [
      _msg('system', 'hidden'),
      _msg('user', 'Plan 3 days in Mogadishu'),
      _msg('assistant', 'Day 1: Lido beach.\nDay 2: old town.'),
      _msg('tool', '{"result":"skipped from transcripts"}'),
    ], when: DateTime(2026, 12, 3, 9, 5));
    expect(md, startsWith('# Trip plan'));
    expect(md, contains('Exported from Telesia on 2026-12-03 09:05'));
    expect(md, contains('### You'));
    expect(md, contains('Plan 3 days in Mogadishu'));
    expect(md, contains('### Nova'));
    expect(md, contains('Day 1: Lido beach.'));
    expect(md, isNot(contains('skipped from transcripts')));
    expect(md, isNot(contains('hidden')));
  });

  test('an empty chat says so instead of printing nothing', () {
    final md = ChatExport.markdown('New chat', 'Telesia', [], when: DateTime(2026, 12, 3));
    expect(md, contains('no messages yet'));
  });

  test('a stopped or failed reply is marked, not silently dropped', () {
    final md = ChatExport.markdown('Bug hunt', 'Telesia', [
      _msg('user', 'find it'),
      _msg('assistant', '', error: 'The answer stopped in the middle of the task'),
      _msg('assistant', 'partial words', stopped: true),
    ]);
    expect(md, contains('Could not finish: The answer stopped in the middle of the task'));
    expect(md, contains('partial words'));
    expect(md, contains('(stopped here)'));
  });

  test('attachment names ride along so the transcript is not a dead end', () {
    final md = ChatExport.markdown('Receipts', 'Telesia', [
      _msg('user', 'what is this?', attachments: [Attachment(name: 'receipt.pdf', mime: 'application/pdf')]),
    ]);
    expect(md, contains('Attachments: receipt.pdf'));
  });

  test('file names stay clean: no path separators, dots or length overflow', () {
    expect(ChatExport.fileName('Trip: plan? * part 1/2'), 'Trip plan part 1 2');
    expect(ChatExport.fileName('...'), 'Chat');
    expect(ChatExport.fileName(''), 'Chat');
    expect(ChatExport.fileName('x').length, 1);
    final long = ChatExport.fileName('a' * 100);
    expect(long.length, lessThanOrEqualTo(60));
    expect(ChatExport.fileName('c:/tmp/x.md'), isNot(contains('/')));
  });
}
