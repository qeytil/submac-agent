import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../models.dart';
import 'house_rules.dart';

/// Where today's allowance stands, in plain terms for the UI.
///
/// This open-source build has no Telesia Cloud, so the allowance is always full and nothing is ever sent anywhere.
/// The type and its members stay because the screens show the same card.
class CloudUsage {
  /// 0..1 of today's allowance used.
  final double ratio;

  /// 'ok' | 'notice' (getting close) | 'light' (shorter replies for the rest of the day) | 'limit' (rests until tomorrow).
  final String state;
  final String message;
  final DateTime? checkedAt;
  const CloudUsage({this.ratio = 0, this.state = 'ok', this.message = '', this.checkedAt});

  bool get near => state == 'notice';
  bool get light => state == 'light';
  bool get resting => state == 'limit';

  /// One friendly line for Settings.
  String get line {
    switch (state) {
      case 'limit':
        return message.isNotEmpty ? message : 'You\'ve done a lot today! Telesia is resting until tomorrow.';
      case 'light':
        return 'Busy day! Replies are a little shorter until tomorrow.';
      case 'notice':
        return 'Most of today\'s allowance is used. It refreshes tomorrow.';
    }
    if (ratio < 0.01) return 'Plenty left for today';
    return '${(100 - ratio * 100).round()}% of today left';
  }
}

/// Today's call minutes (Live voice has its own daily limit, apart from the allowance). Resets at midnight UTC.
///
/// Kept for the screens; with no cloud the reading is fixed and calls only run on the user's own Gemini key.
class CallMinutes {
  final int limitMinutes;
  final int secondsLeft;
  final int usedSeconds;
  final bool enabled;
  /// Midnight UTC, when the minutes come back.
  final DateTime? resetsAt;
  final DateTime? checkedAt;
  const CallMinutes({this.limitMinutes = 15, this.secondsLeft = 15 * 60, this.usedSeconds = 0, this.enabled = true, this.resetsAt, this.checkedAt});

  static CallMinutes? fromJson(Object? j) {
    if (j is! Map) return null;
    int n(Object? v, int d) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? d;
    return CallMinutes(
      limitMinutes: n(j['limit_minutes'], 15),
      secondsLeft: n(j['seconds_left'], 0),
      usedSeconds: n(j['used_seconds'], 0),
      enabled: j['live_enabled'] != false && j['enabled'] != false,
      resetsAt: DateTime.tryParse('${j['resets_at'] ?? ''}')?.toUtc(),
      checkedAt: DateTime.now(),
    );
  }

  /// From yesterday (the day has turned over since): not to be trusted.
  bool get stale => resetsAt != null && DateTime.now().toUtc().isAfter(resetsAt!);

  /// No calls left today (or calls are off for this account), as far as the app last heard.
  bool get out => checkedAt != null && !stale && (!enabled || secondsLeft <= 0);

  /// Whole minutes left, rounded up (59 s left is "1 min").
  int get minutesLeft => (secondsLeft / 60).ceil();

  /// Minutes used, so that used + left always adds up to the limit.
  int get minutesUsed => stale ? 0 : (limitMinutes - minutesLeft).clamp(0, limitMinutes).toInt();

  /// "Calls: 3 of 15 min today" for Settings.
  String get line => !enabled ? 'Calls: switched off for your account' : 'Calls: $minutesUsed of $limitMinutes min today';

  /// When the minutes come back, in the phone's own time ("at 3:00 AM").
  String get resetText {
    final r = (resetsAt ?? _nextUtcMidnight()).toLocal();
    return 'at $resetClock${r.day == DateTime.now().day ? '' : ' tomorrow'}';
  }

  /// The local time of the daily reset, like "3:00 AM" (midnight UTC).
  String get resetClock {
    final r = (resetsAt ?? _nextUtcMidnight()).toLocal();
    final h = r.hour % 12 == 0 ? 12 : r.hour % 12;
    return '$h:${r.minute.toString().padLeft(2, '0')} ${r.hour < 12 ? 'AM' : 'PM'}';
  }

  /// The friendly line when there are no minutes left.
  String get usedUpMessage => !enabled
      ? 'Calls are switched off for your account. You can still type to Telesia.'
      : 'Today\'s call minutes are used up. They come back $resetText. You can still type to Telesia.';

  static DateTime _nextUtcMidnight() {
    final n = DateTime.now().toUtc();
    return DateTime.utc(n.year, n.month, n.day).add(const Duration(days: 1));
  }
}

/// Plan 2.2 background lane: bots and offices have their own share of the daily allowance (about 30%), so they
/// never block the user's own chats. When the share is used they pause until the next UTC day.
///
/// In this build there is no share: background work is never paused.
class BackgroundShare {
  /// 0..1 of the bots' share used today.
  final double ratio;
  /// The server said "background_paused" (or the share is used up) today.
  final bool paused;
  /// UTC day ('2026-10-19') this reading belongs to; a new day starts fresh.
  final String day;
  const BackgroundShare({this.ratio = 0, this.paused = false, this.day = ''});

  static String today() => DateTime.now().toUtc().toIso8601String().substring(0, 10);

  /// From an earlier UTC day: the share has come back since.
  bool get stale => day.isNotEmpty && day != today();

  /// Bot and office work should wait for tomorrow.
  bool get pausedNow => paused && !stale;

  /// "Background work: 12% of today's share" for Settings.
  String get line {
    if (pausedNow) return 'Background work: paused until tomorrow to save your daily allowance';
    final pct = stale ? 0 : (ratio * 100).round().clamp(0, 100);
    return 'Background work: $pct% of today\'s share';
  }
}

/// What the cloud can do right now (switched on and off from the server, no app update needed).
///
/// This build has no cloud: every server-side capability is off. Live voice still works with the user's own
/// Gemini key, and the voice list is the same Google voices the call screen offers.
class CloudFeatures {
  final bool live;
  final bool transcribe;
  final bool image;
  final bool video;
  final List<String> voices;
  const CloudFeatures({this.live = false, this.transcribe = false, this.image = false, this.video = false, this.voices = defaultVoices});
  static const defaultVoices = ['Kore', 'Puck', 'Charon', 'Aoede', 'Fenrir', 'Leda', 'Orus', 'Zephyr'];
}

class CloudException implements Exception {
  final String message;
  final int status;
  final String code;
  /// Vendor and model names are scrubbed here, so a server message never names a provider on screen.
  CloudException(String message, {this.status = 0, this.code = ''}) : message = HouseRules.scrub(message);
  @override
  String toString() => message;
}

/// The Telesia Cloud API, kept as an inert local stand-in for the open-source build.
///
/// The app runs entirely on the phone and on the user's own providers (BYOK). This class keeps the public shape
/// the screens and older code expect, but it has no session, no base URL and no network: `token()` is always empty,
/// `headers()` carries nothing secret, `refreshStatus()` does nothing, and every server-only capability says so.
class Cloud {
  static const providerId = 'telesia';

  /// The old cloud model name, kept only so older saved settings parse. Nothing is sent to it.
  static const telesia = 'telesia';

  /// The old cloud picture model name, kept for compatibility. Picture making is off in this build.
  static const imageModel = 'telesia-image';

  /// The old cloud provider, kept for callers that still ask. It points nowhere and is never used for a call.
  static final ProviderConfig provider = ProviderConfig(
    id: providerId,
    name: 'Telesia',
    baseUrl: '',
    defaultModel: telesia,
    models: const [telesia, imageModel],
  );

  static bool isCloud(ProviderConfig p) => p.id == providerId;

  static final usage = ValueNotifier<CloudUsage>(const CloudUsage());
  static final features = ValueNotifier<CloudFeatures>(const CloudFeatures());
  static final calls = ValueNotifier<CallMinutes>(const CallMinutes());
  static final background = ValueNotifier<BackgroundShare>(const BackgroundShare());

  /// Background work was refused today (429 background_paused): bots and offices wait for the next UTC day.
  static void markBackgroundPaused() =>
      background.value = BackgroundShare(ratio: 1, paused: true, day: BackgroundShare.today());

  /// The bots' share from a reply. Kept for the native bridge; with no cloud nothing reports a share.
  static void noteBackgroundShare(String raw) {
    final bg = double.tryParse(raw);
    if (bg == null) return;
    final cur = background.value;
    if (!cur.pausedNow) {
      final r = bg.clamp(0.0, 1.0).toDouble();
      background.value = BackgroundShare(ratio: r, paused: r >= 1, day: BackgroundShare.today());
    }
  }

  /// Time until the share comes back (midnight UTC), plus a few minutes so the server has turned the day too.
  static Duration untilBackgroundResets() {
    final n = DateTime.now().toUtc();
    return DateTime.utc(n.year, n.month, n.day + 1, 0, 5).difference(n);
  }

  /// No account, no token. A caller that asks still gets a value, never a network round trip or an error.
  static Future<String> token() async => '';

  /// Headers for a cloud request. With no cloud there is no session, no key and no region: only the content type
  /// the old callers expect, plus the source label when one is given.
  static Future<Map<String, String>> headers({String source = 'agent', bool json = true, bool background = false}) async => {
        if (json) 'Content-Type': 'application/json',
        if (source.isNotEmpty) 'x-telesia-source': source,
        if (background) 'x-telesia-lane': 'background',
      };

  /// The server used to report the context window, billing and allowance on every reply. With no cloud there is
  /// nothing to read, so this is a no-op kept for the old call sites.
  static void readHeaders(Map<String, String> h, {bool filtered = false}) {}

  /// Turns a cloud error body into a calm message (never a provider name or raw error).
  static CloudException errorFrom(int status, String body) {
    var code = '';
    var msg = '';
    try {
      final j = jsonDecode(body);
      final e = j is Map ? j['error'] : null;
      if (e is Map) {
        code = '${e['code'] ?? ''}';
        msg = '${e['message'] ?? ''}';
      }
    } catch (_) {}
    if (status == 401 && code.isEmpty) code = 'auth';
    if (msg.isEmpty) {
      msg = status == 401
          ? 'That request needs an account this build doesn\'t use. Pick your own model in Settings → Models.'
          : status == 429
              ? 'Telesia is very busy right now. Please try again in a moment.'
              : status >= 500 || status == 0
                  ? 'Telesia couldn\'t get an answer just now. Please try again in a moment.'
                  : 'Something went wrong. Please try again.';
    }
    return CloudException(msg, status: status, code: code);
  }

  /// Refreshes today's allowance and what the cloud can do. There is no cloud: the offline defaults already hold.
  static Future<void> refreshStatus({bool force = false}) async {}

  /// A short-lived pass for one Live voice session. This build has no cloud passes: calls run on the user's own
  /// Gemini key from Settings → Voice.
  static Future<({String token, String model, String wsUrl, String callId, int secondsLeft, int heartbeat})> liveToken(
      {String? callId, int? seconds}) async {
    throw CloudException('Live calls need your own Gemini key in Settings → Voice.', code: 'live_off');
  }

  /// The call's heartbeat. With no cloud there is nothing to report and no limit to enforce.
  static Future<({int secondsLeft, bool stop, bool ok})?> liveUsage(String callId, int seconds, {bool end = false}) async => null;

  /// A recording turned into text. This build has no transcription service.
  static Future<String> transcribe(List<int> bytes, {String mime = 'audio/mp4', String? prompt}) async {
    throw CloudException('Turning recordings into text needs a cloud service this build doesn\'t use.');
  }

  /// A generated picture. This build has no picture service; the user's own media providers make pictures.
  static Future<List<int>> image(String prompt, {String size = '1024x1024'}) async {
    throw CloudException('Picture making is off in this build. Set up a media provider in Settings.');
  }
}
