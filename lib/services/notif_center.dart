import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'notif_text.dart';

/// The owner's notification choices and a small history of recent notifications (owner 2026-12-03:
/// "the notification system is poor"). Before this, Settings had one switch and every result was
/// posted even at night; results vanished once dismissed.
///
/// What the owner can now choose (Settings > Notifications):
/// - results from Telesia, from bots, from teams: on/off each;
/// - quiet hours: a daily window in which result notifications wait in the history instead of popping
///   (urgent ones — "needs your OK", "[needs you]", a missed call — still come through);
/// - the recent list: the last notifications with what they said, tap to open the chat, clear when read.
///
/// All Dart-side: Android channels keep their own sound/vibration settings (Notifier.kt is untouched).
class NotifCenter extends ChangeNotifier {
  NotifCenter._();
  static final I = NotifCenter._();

  static const _kQuietOn = 'notif_quiet_on';
  static const _kQuietStart = 'notif_quiet_start';
  static const _kQuietEnd = 'notif_quiet_end';
  static const _kAllowAgent = 'notif_allow_agent';
  static const _kAllowBots = 'notif_allow_bots';
  static const _kAllowTeams = 'notif_allow_teams';
  static const _kHistory = 'notif_history_v1';

  /// How many notifications the recent list keeps.
  static const historyCap = 50;

  bool quietOn = false;
  String quietStart = '22:00';
  String quietEnd = '07:00';
  bool allowAgent = true;
  bool allowBots = true;
  bool allowTeams = true;

  final List<NotifNote> _history = [];
  Iterable<NotifNote> get history => List.unmodifiable(_history);

  SharedPreferences? _p;
  bool _loaded = false;
  int _dirty = 0;

  Future<SharedPreferences> _prefs() async => _p ??= await SharedPreferences.getInstance();

  /// Load once before the first read (AppState init); never throws.
  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final p = await _prefs();
      quietOn = p.getBool(_kQuietOn) ?? false;
      quietStart = p.getString(_kQuietStart) ?? quietStart;
      quietEnd = p.getString(_kQuietEnd) ?? quietEnd;
      allowAgent = p.getBool(_kAllowAgent) ?? true;
      allowBots = p.getBool(_kAllowBots) ?? true;
      allowTeams = p.getBool(_kAllowTeams) ?? true;
      final raw = p.getString(_kHistory);
      if (raw != null && raw.isNotEmpty) {
        _history
          ..clear()
          ..addAll([
            for (final e in (jsonDecode(raw) as List)) if (e is Map) NotifNote.fromJson(Map<String, dynamic>.from(e)),
          ]);
      }
    } catch (e) {
      debugPrint('NotifCenter load failed: $e');
    }
  }

  void _changed() {
    _dirty++;
    notifyListeners();
  }

  Future<void> setQuietOn(bool v) async {
    quietOn = v;
    _changed();
    await _save();
  }

  Future<void> setQuietTime({required bool start, required String value}) async {
    final v = NotifCenter.normTime(value) ?? (start ? quietStart : quietEnd);
    if (start) {
      quietStart = v;
    } else {
      quietEnd = v;
    }
    _changed();
    await _save();
  }

  Future<void> setAllow(NotifFrom from, bool v) async {
    switch (from) {
      case NotifFrom.agent:
        allowAgent = v;
      case NotifFrom.bot:
        allowBots = v;
      case NotifFrom.team:
        allowTeams = v;
      case NotifFrom.work:
        return;
    }
    _changed();
    await _save();
  }

  bool get allowAll => allowAgent && allowBots && allowTeams;

  Future<void> _save() async {
    try {
      final p = await _prefs();
      await p.setBool(_kQuietOn, quietOn);
      await p.setString(_kQuietStart, quietStart);
      await p.setString(_kQuietEnd, quietEnd);
      await p.setBool(_kAllowAgent, allowAgent);
      await p.setBool(_kAllowBots, allowBots);
      await p.setBool(_kAllowTeams, allowTeams);
    } catch (e) {
      debugPrint('NotifCenter save failed: $e');
    }
  }

  /// "HH:MM" in phone time, or null when it does not parse. "9:5" becomes "09:05".
  static String? normTime(String s) {
    final m = RegExp(r'^(\d{1,2}):(\d{1,2})$').firstMatch(s.trim());
    if (m == null) return null;
    final h = int.parse(m.group(1)!), min = int.parse(m.group(2)!);
    if (h > 23 || min > 59) return null;
    return '${h.toString().padLeft(2, '0')}:${min.toString().padLeft(2, '0')}';
  }

  /// True when [at] (phone time) sits in the quiet window. A window like 22:00 -> 07:00 crosses midnight;
  /// an equal start and end means nothing is quiet. Bad stored strings count as quiet-off.
  static bool isQuiet({required bool on, required String start, required String end, DateTime? at}) {
    if (!on) return false;
    final a = normTime(start), b = normTime(end);
    if (a == null || b == null) return false;
    if (a == b) return false;
    final t = at ?? DateTime.now();
    final mins = t.hour * 60 + t.minute;
    final s = _mins(a), e = _mins(b);
    return s < e ? (mins >= s && mins < e) : (mins >= s || mins < e);
  }

  static int _mins(String hhmm) {
    final p = hhmm.split(':');
    return int.parse(p[0]) * 60 + int.parse(p[1]);
  }

  /// Whether a result notification may pop now, and if not, why. [urgent] notes (needs your OK,
  /// "[needs you]", a missed call) always come through. Muted by the sender's switch first, then by
  /// quiet hours.
  NotifDecision decide(NotifFrom from, {required bool urgent, DateTime? now}) {
    final allowed = switch (from) {
      NotifFrom.agent => allowAgent,
      NotifFrom.bot => allowBots,
      NotifFrom.team => allowTeams,
      NotifFrom.work => true,
    };
    if (!allowed) return NotifDecision.off;
    if (!urgent && isQuiet(on: quietOn, start: quietStart, end: quietEnd, at: now)) return NotifDecision.quiet;
    return NotifDecision.show;
  }

  /// Remember a notification in the recent list (newest first, at most [historyCap]). [muted] notes
  /// were held back by quiet hours — they are here so the owner can catch up in the morning.
  Future<void> record({
    required NotifFrom from,
    required String title,
    required String body,
    required String payload,
    bool muted = false,
    DateTime? at,
  }) async {
    if (title.isEmpty && body.isEmpty) return;
    _history.insert(0, NotifNote(at: at ?? DateTime.now(), from: from, title: title, body: body, payload: payload, muted: muted));
    if (_history.length > historyCap) _history.removeRange(historyCap, _history.length);
    _changed();
    await _saveHistory();
  }

  Future<void> clearHistory() async {
    _history.clear();
    _changed();
    await _saveHistory();
  }

  Future<void> _saveHistory() async {
    try {
      final p = await _prefs();
      await p.setString(_kHistory, jsonEncode([for (final n in _history) n.toJson()]));
    } catch (e) {
      debugPrint('NotifCenter history save failed: $e');
    }
  }

  /// The history's version, so the UI can rebuild when it changes without comparing lists.
  int get revision => _dirty;

  /// Tests start from a clean slate (a fresh singleton state, so the next load re-reads prefs).
  @visibleForTesting
  void resetForTest() {
    quietOn = false;
    quietStart = '22:00';
    quietEnd = '07:00';
    allowAgent = true;
    allowBots = true;
    allowTeams = true;
    _history.clear();
    _p = null;
    _loaded = false;
    _dirty++;
    notifyListeners();
  }
}

/// What the center decided about a notification.
enum NotifDecision {
  /// Post it.
  show,

  /// Hold it: quiet hours. It is recorded in the history, not shown on the phone.
  quiet,

  /// The owner switched this sender off. Not recorded at all.
  off,
}

/// One row of the recent list.
class NotifNote {
  const NotifNote({required this.at, required this.from, required this.title, required this.body, required this.payload, required this.muted});

  final DateTime at;
  final NotifFrom from;
  final String title;
  final String body;

  /// Where a tap opens ('conv/<id>', 'botchat/<bot>', 'office/<team>') — the same payload a
  /// notification itself carries.
  final String payload;
  final bool muted;

  Map<String, dynamic> toJson() => {
        'at': at.toIso8601String(),
        'from': from.name,
        'title': title,
        'body': body,
        'payload': payload,
        'muted': muted,
      };

  factory NotifNote.fromJson(Map<String, dynamic> j) => NotifNote(
        at: DateTime.tryParse('${j['at']}') ?? DateTime.now(),
        from: _fromName('${j['from']}'),
        title: '${j['title'] ?? ''}',
        body: '${j['body'] ?? ''}',
        payload: '${j['payload'] ?? ''}',
        muted: j['muted'] == true,
      );

  static NotifFrom _fromName(String s) {
    for (final f in NotifFrom.values) {
      if (f.name == s) return f;
    }
    return NotifFrom.agent;
  }
}
