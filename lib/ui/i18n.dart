import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The app's own language is English (owner 2026-11-08: the app shows English only; the reply language is a separate
/// setting). [AppLang.I] stays for the few callers that asked which language to use, and always answers English.
class AppLang extends ChangeNotifier {
  AppLang._();
  static final I = AppLang._();

  static const _key = 'ui_language';

  /// Ignored: the app is English only. Kept so older code and tests can still set it.
  String choice = 'en';

  String get code => 'en';
  Locale get locale => const Locale('en');
  bool get rtl => false;

  Future<void> load() async {
    // English only: drop any language a past version saved.
    try {
      final p = await SharedPreferences.getInstance();
      await p.remove(_key);
    } catch (_) {}
  }

  Future<void> set(String c) async {
    choice = 'en';
    notifyListeners();
  }
}

/// The app's own words (English). `tr('Settings')` looks the key up in [Strings.table] (which may reword it) and fills
/// `{name}`-style holes from [args].
String tr(String en, [Map<String, String> args = const {}]) {
  var s = Strings.table['en']?[en] ?? en;
  args.forEach((k, v) => s = s.replaceAll('{$k}', v));
  return s;
}

/// Reworded English for the app. A key is the English text in the code;
/// when there is no entry here, [tr] shows the key as it is.
class Strings {
  Strings._();

  static const Map<String, Map<String, String>> table = {
    // English overrides for keys whose wording the app rewords; empty when there are none.
    'en': {},
  };
}
