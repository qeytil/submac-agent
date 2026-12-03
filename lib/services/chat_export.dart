import '../models.dart';

/// Exports a chat as a readable Markdown transcript (owner, 2026-12-03: "save a conversation I can keep").
/// The transcript builder is pure so the format is testable; the tool router saves the file into the
/// workspace's Documents folder (same place make_document writes, so it shows up in Files).
class ChatExport {
  ChatExport._();

  static const tool = 'export_chat';
  static const names = {tool};

  /// The tool the model calls. Writing the file is an action (behind "Let it take action"), the
  /// transcript lands in Documents so the Files screen shows it.
  static final Map<String, dynamic> definition = {
    'type': 'function',
    'function': {
      'name': tool,
      'description': 'Save this conversation as a clean Markdown file the user can keep, share or print '
          '(a transcript). Use when the user asks to export, download, save or share the chat or a '
          'transcript of it. Show the result with a ```file card holding the returned path.',
      'parameters': {
        'type': 'object',
        'properties': {
          'title': {'type': 'string', 'description': 'Optional heading for the file; the chat\'s name is used when left out.'},
          'last': {'type': 'number', 'description': 'Optional: only the most recent N user+assistant messages (whole chat when left out).'},
        },
        'required': [],
      },
    },
  };

  static final List<Map<String, dynamic>> definitions = [definition];


  /// Who said each line: the user is always "You", the assistant is the bot's name in a bot chat,
  /// or Telesia in its own.
  static String markdown(String title, String who, List<ChatMessage> messages, {DateTime? when}) {
    final now = when ?? DateTime.now();
    final two = (int n) => n.toString().padLeft(2, '0');
    final date = '${now.year}-${two(now.month)}-${two(now.day)} ${two(now.hour)}:${two(now.minute)}';
    final sb = StringBuffer('# $title\n\n');
    sb.writeln('_Exported from Telesia on $date._');
    var wrote = 0;
    for (final m in messages) {
      if (m.role != 'user' && m.role != 'assistant') continue;
      final text = m.content.trim();
      final isUser = m.role == 'user';
      sb.writeln();
      sb.writeln('### ${isUser ? 'You' : who}');
      sb.writeln();
      if (text.isEmpty) {
        // An answer that never got words: a stop, an error, or a reply made only of cards.
        if (m.error != null && m.error!.trim().isNotEmpty) {
          sb.writeln('_Could not finish: ${m.error!.trim()}_');
        } else if (m.stopped) {
          sb.writeln('_(stopped here)_');
        } else {
          continue;
        }
      } else {
        sb.write(text);
        if (m.stopped) sb.write('\n\n_(stopped here)_');
        sb.writeln();
      }
      final names = m.attachments.map((a) => a.name).where((n) => n.isNotEmpty).toList();
      if (names.isNotEmpty) sb.writeln('\n_Attachments: ${names.join(', ')}_');
      wrote++;
    }
    if (wrote == 0) sb.writeln('\n_(this chat has no messages yet)_');
    return sb.toString();
  }

  /// A tidy file name from the chat's title: "Trip plan 🌍?" -> "Trip plan".
  static String fileName(String title) {
    var t = title.trim();
    if (t.isEmpty) t = 'Chat';
    final bad = RegExp(r'[\\/:*?"<>|]+');
    t = t.replaceAll(bad, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    while (t.endsWith('.')) {
      t = t.substring(0, t.length - 1).trim();
    }
    if (t.isEmpty) t = 'Chat';
    if (t.length > 60) t = t.substring(0, 60).trim();
    while (t.endsWith('.')) {
      t = t.substring(0, t.length - 1).trim();
    }
    if (t.isEmpty) t = 'Chat';
    return t;
  }
}
