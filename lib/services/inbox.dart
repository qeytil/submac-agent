import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// One item in "From Telesia": a message from the Telesia team, a reward grant, or an earned-reward notice.
class InboxItem {
  final String id;
  final String kind; // admin_message | reward_grant | reward_earned
  String title;
  String body;
  final bool inChat;
  DateTime? readAt;
  final bool deleted;
  final DateTime createdAt;
  final DateTime updatedAt;

  InboxItem({
    required this.id,
    required this.kind,
    required this.title,
    required this.body,
    required this.inChat,
    required this.readAt,
    required this.deleted,
    required this.createdAt,
    required this.updatedAt,
  });

  bool get unread => readAt == null;

  factory InboxItem.fromJson(Map<String, dynamic> j) => InboxItem(
        id: '${j['id']}',
        kind: '${j['kind'] ?? 'admin_message'}',
        title: '${j['title'] ?? ''}',
        body: '${j['body'] ?? ''}',
        inChat: j['in_chat'] == true,
        readAt: DateTime.tryParse('${j['read_at'] ?? ''}')?.toLocal(),
        deleted: j['deleted'] == true,
        createdAt: DateTime.tryParse('${j['created_at'] ?? ''}')?.toLocal() ?? DateTime.now(),
        updatedAt: DateTime.tryParse('${j['updated_at'] ?? ''}')?.toLocal() ?? DateTime.now(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind,
        'title': title,
        'body': body,
        'in_chat': inChat,
        'read_at': readAt?.toUtc().toIso8601String(),
        'deleted': deleted,
        'created_at': createdAt.toUtc().toIso8601String(),
        'updated_at': updatedAt.toUtc().toIso8601String(),
      };
}

/// "From Telesia": this offline build has no team account, so there is nothing new to fetch. The phone keeps any
/// items it already has and marking them read stays local. The class keeps its shape so the screens compile.
class Inbox extends ChangeNotifier {
  Inbox._();
  static final I = Inbox._();

  static const _cacheKey = 'inbox_cache';

  final List<InboxItem> _all = [];
  final unread = ValueNotifier<int>(0);
  bool loading = false;
  DateTime? fetched;

  /// Visible items, newest first.
  List<InboxItem> get items => [for (final i in _all) if (!i.deleted) i];

  /// AppState mirrors in-chat items into the Telesia team chat (all items, including deleted ones, so it can remove them).
  Future<void> Function(List<InboxItem> all)? onChatItems;

  Future<void> init() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_cacheKey);
      if (raw != null && raw.isNotEmpty) {
        _all
          ..clear()
          ..addAll([for (final e in jsonDecode(raw) as List) if (e is Map) InboxItem.fromJson(Map<String, dynamic>.from(e))]);
        _count();
      }
    } catch (_) {}
  }

  void _count() {
    unread.value = items.where((i) => i.unread).length;
  }

  Future<void> _save() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_cacheKey, jsonEncode([for (final i in _all.take(200)) i.toJson()]));
    } catch (_) {}
  }

  Future<void> clear() async {
    _all.clear();
    _count();
    notifyListeners();
    try {
      (await SharedPreferences.getInstance()).remove(_cacheKey);
    } catch (_) {}
  }

  /// Nothing to pull: the account version of this app had a server inbox.
  Future<void> refresh() async {
    if (loading) return;
    fetched ??= DateTime.now();
    notifyListeners();
  }

  InboxItem? byId(String id) => _all.where((i) => i.id == id).firstOrNull;

  /// Marks items read (or unread) on this phone.
  Future<void> mark(List<String> ids, {bool read = true}) async {
    if (ids.isEmpty) return;
    for (final i in _all) {
      if (ids.contains(i.id)) i.readAt = read ? (i.readAt ?? DateTime.now()) : null;
    }
    _count();
    notifyListeners();
    await _save();
  }

  Future<void> markAllRead() => mark([for (final i in items) if (i.unread) i.id]);
}
