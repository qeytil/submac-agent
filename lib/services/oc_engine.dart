import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// The opencode engine Telesia runs, and what the newest one is. The engine is a native binary that ships inside the
/// Telesia APK (Android runs no code from a writable folder), so a new engine arrives with a Telesia update. Keep
/// [version] in step with the `OC=` pin in tools/build_apk.sh.
class OcEngine {
  OcEngine._();

  /// The engine bundled in this build (the `OC=` pin in the APK build).
  static const version = '1.19.6';

  static const _latestUrl = 'https://api.github.com/repos/anomalyco/opencode/releases/latest';

  /// The newest engine tag if it is newer than [version], else null. Settings and the startup check watch this.
  static final ValueNotifier<String?> available = ValueNotifier<String?>(null);

  static DateTime _lastCheck = DateTime.fromMillisecondsSinceEpoch(0);

  /// The newest published engine tag without its leading `v` (e.g. "1.19.6"), or null when it cannot be checked.
  static Future<String?> latest() async {
    try {
      final r = await http
          .get(Uri.parse(_latestUrl), headers: const {'Accept': 'application/vnd.github+json', 'User-Agent': 'telesia'})
          .timeout(const Duration(seconds: 15));
      if (r.statusCode != 200) return null;
      final j = jsonDecode(r.body);
      if (j is! Map) return null;
      final t = '${j['tag_name'] ?? ''}'.trim();
      if (t.isEmpty) return null;
      return t.startsWith('v') ? t.substring(1) : t;
    } catch (_) {
      return null;
    }
  }

  /// Checks quietly (at most once every 6 hours) and updates [available]. Called at startup and on resume; never
  /// prompts by itself — Settings > Engine shows it, and updating the engine means updating Telesia.
  static Future<void> checkQuietly() async {
    if (DateTime.now().difference(_lastCheck) < const Duration(hours: 6)) return;
    _lastCheck = DateTime.now();
    final v = await latest();
    available.value = (v != null && newer(v, version)) ? v : null;
  }

  /// Forces a fresh check now (the manual "Check for updates" action).
  static Future<String?> checkNow() async {
    _lastCheck = DateTime.now();
    final v = await latest();
    available.value = (v != null && newer(v, version)) ? v : null;
    return v;
  }

  /// True when dotted version [a] is newer than [b].
  static bool newer(String a, String b) {
    final x = a.split('.').map((s) => int.tryParse(s) ?? 0).toList();
    final y = b.split('.').map((s) => int.tryParse(s) ?? 0).toList();
    final n = x.length > y.length ? x.length : y.length;
    for (var i = 0; i < n; i++) {
      final xi = i < x.length ? x[i] : 0;
      final yi = i < y.length ? y[i] : 0;
      if (xi != yi) return xi > yi;
    }
    return false;
  }
}
