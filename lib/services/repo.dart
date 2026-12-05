import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../models.dart';
import 'chat_store.dart';

const _uuid = Uuid();

/// Chats, settings and attachments — all on this phone.
///
/// This open-source build has no account and no backup: every chat lives in full in [ChatStore], attachments stay
/// in the agent's own workspace, and the few account settings (about you, how to respond) live in a local JSON file.
/// Nothing is ever uploaded. The methods keep their old names so the rest of the app does not special-case it.
class Repo {
  /// Kept for older saved data and callers; with no backup these only describe the old layout.
  static const backupRecentChats = 50;
  static const archiveAfterDays = 30;
  static const toolNoteChars = 300;
  static const toolInputChars = 2000;
  static const pageSize = 50;
  static const archiveBatch = 15;
  static const archiveBucket = 'chat-archives';

  final store = ChatStore();

  /// Test seam: a user id without an account (chats are then kept under that id's folder).
  @visibleForTesting
  String? testUserId;

  String? get userId => testUserId;

  /// CB-18: chats deleted on this phone this session. A late write from a run that was still finishing (a step that
  /// ignored stop) is ignored instead of bringing the chat back as an unknown entry.
  final Set<String> _deletedHere = {};

  @visibleForTesting
  bool wasDeletedHere(String id) => _deletedHere.contains(id);

  /// No account, so no email. Kept for the screens that show it.
  String? get email => null;

  Future<ChatStore> _s() async {
    await store.open(userId ?? '');
    return store;
  }

  /// When the last backup round finished. There is no backup, so always null.
  DateTime? lastBackup;

  /// Nothing waits to be backed up: there is nowhere to send it.
  bool get backupWaiting => false;

  // ---------- chat list ----------
  static Conversation _conv(Map<String, dynamic> m) => Conversation.fromJson(m);

  /// The chats on this phone, newest first. Instant, works offline.
  Future<List<Conversation>> localConversations() async {
    final s = await _s();
    final l = [for (final m in s.index.values) if (m['_unknown'] != true) _conv(m)];
    l.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return l;
  }

  /// The chat list (there is no account backup to join any more).
  Future<List<Conversation>> listConversations() => localConversations();

  Future<Conversation> createConversation({String title = 'New chat', String? model}) async {
    final s = await _s();
    final now = ChatStore.iso(DateTime.now());
    final id = _uuid.v4();
    s.index[id] = {
      'id': id,
      'title': title,
      'model': model,
      'pinned': false,
      'archived': false,
      'created_at': now,
      'updated_at': now,
      '_remote': true,
      '_dirty': false,
      '_local': true,
    };
    await s.chatOrNew(id);
    s.markChanged(id);
    return _conv(s.index[id]!);
  }

  Future<void> updateConversation(String id, Map<String, dynamic> fields, {bool touch = true}) async {
    final s = await _s();
    final m = s.index[id];
    if (m == null) return;
    m.addAll(fields);
    if (touch) m['updated_at'] = ChatStore.iso(DateTime.now());
    m['_dirty'] = false;
    s.markIndex();
  }

  /// [keepWritable]: a chat whose id is reused afterwards (a bot's chat), so later writes to it are allowed.
  Future<void> deleteConversation(String id, {bool keepWritable = false}) async {
    if (!keepWritable) _deletedHere.add(id);
    final s = await _s();
    await s.forget(id);
  }

  /// [keepWritable]: chat ids reused afterwards (bots' chats), so later writes to them are allowed.
  Future<void> deleteAllConversations({Set<String> keepWritable = const {}}) async {
    final s = await _s();
    _deletedHere.addAll(s.index.keys.where((id) => !keepWritable.contains(id)));
    await s.wipe();
  }

  // ---------- messages ----------
  static List<ChatMessage> _msgs(LocalChat c) => [for (final r in c.rows) ChatStore.messageOf(r)];

  /// A chat's messages, from the phone.
  Future<List<ChatMessage>> listMessages(String conversationId) async {
    final s = await _s();
    final c = await s.chat(conversationId);
    return c == null ? <ChatMessage>[] : _msgs(c);
  }

  /// Where a just-removed row was, so "remove then save again" (an edit) keeps its place.
  final Map<String, (String, int, String)> _tomb = {};

  Future<void> insertMessage(String conversationId, ChatMessage m) async {
    if (_deletedHere.contains(conversationId)) return;
    final s = await _s();
    final id = conversationId;
    var meta = s.index[id];
    if (meta == null) {
      meta = {'id': id, 'updated_at': ChatStore.iso(DateTime.now()), '_remote': true, '_unknown': true, '_local': false};
      s.index[id] = meta;
    }
    final c = await s.chatOrNew(id);
    final i = c.rows.indexWhere((r) => r['id'] == m.id);
    final t = _tomb.remove(m.id);
    if (i >= 0) {
      c.rows[i] = ChatStore.rowOf(m, (c.rows[i]['created_at'] ?? s.stamp()) as String);
    } else if (t != null && t.$1 == id) {
      c.rows.insert(t.$2.clamp(0, c.rows.length), ChatStore.rowOf(m, t.$3));
    } else {
      c.rows.add(ChatStore.rowOf(m, s.stamp()));
    }
    c.dirty.add(m.id);
    c.deletes.remove(m.id);
    meta['updated_at'] = ChatStore.iso(DateTime.now());
    meta['_dirty'] = false;
    s.markChanged(id);
  }

  Future<void> deleteMessages(List<String> ids) async {
    if (ids.isEmpty) return;
    final s = await _s();
    final left = ids.toSet();
    for (final c in s.loaded) {
      for (var i = c.rows.length - 1; i >= 0; i--) {
        final rid = c.rows[i]['id'];
        if (rid is String && left.contains(rid)) {
          _tomb[rid] = (c.id, i, (c.rows[i]['created_at'] ?? '') as String);
          c.rows.removeAt(i);
          c.dirty.remove(rid);
          c.deletes.add(rid);
          left.remove(rid);
          s.markChanged(c.id);
        }
      }
    }
    if (left.isNotEmpty) {
      s.orphanDeletes.addAll(left);
      s.markIndex();
    }
    if (_tomb.length > 300) _tomb.clear();
  }

  // ---------- backup (gone) ----------
  /// Writes waiting chat files to disk now (app going to the background).
  Future<void> flush() => store.flush();

  /// The note a tool row kept in the old backup.
  static String toolNote(String s) {
    final t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (t.length <= toolNoteChars) return t;
    var cut = toolNoteChars - 1;
    final u = t.codeUnitAt(cut - 1);
    if (u >= 0xD800 && u <= 0xDBFF) cut--;
    return '${t.substring(0, cut)}…';
  }

  /// A row as the old backup kept it: never a raw tool result. Kept because saved chats and tests still use it.
  static Map<String, dynamic> forBackup(Map<String, dynamic> r, String convId) {
    final role = (r['role'] ?? 'assistant') as String;
    var content = (r['content'] ?? '') as String;
    if (role == 'tool' && r['name'] == 'whatsapp') content = 'WhatsApp result (kept on the phone only)';
    if (role == 'tool') content = toolNote(content);
    final calls = r['tool_calls'] as List?;
    return {
      'id': r['id'],
      'conversation_id': convId,
      'role': role,
      'content': content,
      'tool_calls': calls == null
          ? null
          : [
              for (final c in calls)
                if (c is Map) _trimCall(Map<String, dynamic>.from(c)),
            ],
      'tool_call_id': r['tool_call_id'],
      'name': r['name'],
      'attachments': r['attachments'],
      'created_at': (r['created_at'] ?? '') == '' ? ChatStore.iso(DateTime.now()) : r['created_at'],
    };
  }

  static Map<String, dynamic> _trimCall(Map<String, dynamic> c) {
    final fn = Map<String, dynamic>.from((c['function'] as Map?) ?? const {});
    final args = (fn['arguments'] ?? '') as String;
    if (fn['name'] == 'whatsapp') {
      var act = '';
      try {
        act = '${(jsonDecode(args) as Map)['action'] ?? ''}';
      } catch (_) {}
      fn['arguments'] = jsonEncode({'action': act, 'note': 'kept on the phone only'});
      return {...c, 'function': fn};
    }
    if (args.length > toolInputChars) fn['arguments'] = jsonEncode({'note': 'Long input kept on the phone only'});
    return {...c, 'function': fn};
  }

  /// There is no account backup; the local files are already saved.
  Future<bool> sync() async {
    await store.flush();
    return true;
  }

  /// No account backup to pack old chats into.
  Future<int> archiveOld({Set<String> skip = const {}}) async => 0;

  // ---------- attachments & settings ----------
  /// Attachments stay on this phone: their workspace copy is the attachment. No upload.
  Future<String?> uploadAttachment(String conversationId, Attachment a) async =>
      (a.localPath != null && a.localPath!.isNotEmpty) ? a.localPath : null;

  Future<Uint8List> downloadAttachment(String path) => File(path).readAsBytes();

  Future<File> _settingsFile() async {
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}/chats/local');
    await dir.create(recursive: true);
    return File('${dir.path}/settings.json');
  }

  Future<Map<String, dynamic>> loadSettings() async {
    try {
      final f = await _settingsFile();
      if (!await f.exists()) return {};
      final j = jsonDecode(await f.readAsString());
      return j is Map ? Map<String, dynamic>.from(j) : {};
    } catch (_) {
      return {};
    }
  }

  Future<void> saveSettings(Map<String, dynamic> settings) async {
    try {
      final f = await _settingsFile();
      await f.writeAsString(jsonEncode(settings), flush: true);
    } catch (_) {}
  }

  /// No account; just make sure the local chat files are on disk.
  Future<void> signOut() => store.flush();
}
