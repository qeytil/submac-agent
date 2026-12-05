import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

/// Product analytics were sent to Telesia's server. This offline build sends nothing: [log] and [flush] do nothing.
/// The helpers stay so the call sites keep compiling; [once] still uses local preferences.
class Events {
  Events._();
  static final I = Events._();

  static const _replyWindow = Duration(hours: 24);
  SharedPreferences? _prefs;

  Future<SharedPreferences> _p() async => _prefs ??= await SharedPreferences.getInstance();

  /// No telemetry.
  void log(String kind, {String? botId, Map<String, Object>? props}) {}

  /// Nothing queued.
  Future<void> flush() async {}

  /// True only the first time [key] is seen on this phone.
  Future<bool> once(String key) async {
    try {
      final p = await _p();
      if (p.getBool('ev_once_$key') == true) return false;
      await p.setBool('ev_once_$key', true);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// A bot was hired: remembers when, for kept_7d. Nothing is sent.
  void hired(String botId, String origin) => unawaited(_markHired(botId));

  Future<void> _markHired(String botId) async {
    try {
      final p = await _p();
      await p.setString('ev_hire_$botId', DateTime.now().toUtc().toIso8601String());
      await p.remove('ev_once_k7_$botId');
    } catch (_) {}
  }

  /// A bot's first visible result after it joined. Nothing is sent.
  void result(String botId, String kind) => unawaited(once('fr_$botId'));

  /// A bot sent the owner a message. Nothing is sent.
  void botMessaged(String botId) => unawaited(_botMessaged(botId));

  Future<void> _botMessaged(String botId) async {
    try {
      final p = await _p();
      await _settle(p, botId, force: true);
      await p.setString('ev_msg_$botId', DateTime.now().toUtc().toIso8601String());
    } catch (_) {}
  }

  /// The owner wrote in a bot's chat. Nothing is sent.
  void ownerWrote(String botId) => unawaited(_ownerWrote(botId));

  Future<void> _ownerWrote(String botId) async {
    try {
      final p = await _p();
      await p.remove('ev_msg_$botId');
    } catch (_) {}
  }

  Future<void> _settle(SharedPreferences p, String botId, {bool force = false}) async {
    final at = DateTime.tryParse(p.getString('ev_msg_$botId') ?? '');
    if (at == null) return;
    if (!force && DateTime.now().toUtc().difference(at) < _replyWindow) return;
    await p.remove('ev_msg_$botId');
  }

  /// Settles local bookkeeping only.
  Future<void> sweep(Iterable<(String, bool)> bots) async {
    try {
      final p = await _p();
      for (final (id, active) in bots) {
        await _settle(p, id);
        final hiredAt = DateTime.tryParse(p.getString('ev_hire_$id') ?? '');
        if (hiredAt == null) continue;
        if (!active) {
          await p.remove('ev_hire_$id');
          continue;
        }
        if (DateTime.now().toUtc().difference(hiredAt) >= const Duration(days: 7)) await once('k7_$id');
      }
    } catch (_) {}
  }
}
