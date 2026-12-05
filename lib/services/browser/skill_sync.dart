import 'package:flutter/foundation.dart';

import 'playbook.dart';
import 'site_skills.dart';

/// Site skills used to follow the account between phones. This offline build keeps every skill in this phone's
/// [SiteSkills] folder and sends nothing. The class keeps its shape so the lifecycle hooks keep compiling.
class SkillSync {
  SkillSync._();
  static final SkillSync I = SkillSync._();

  /// Why the last round failed ('' when it did not). Always empty here.
  final ValueNotifier<String> lastError = ValueNotifier('');

  /// When the last round finished: local saves are instant.
  DateTime? lastSync;

  /// A time as the account kept it (UTC), or null when it cannot be read.
  static DateTime? when(Object? v) {
    final s = '${v ?? ''}'.trim();
    return s.isEmpty ? null : DateTime.tryParse(s)?.toUtc();
  }

  static String _localIso(Object? v) => (when(v) ?? DateTime.now()).toLocal().toIso8601String();

  /// A playbook from a row of the old account (null when it holds no steps).
  static Playbook? playbookOf(Map<String, dynamic> m) {
    final id = '${m['skill_id'] ?? ''}'.trim();
    final steps = [
      for (final s in (m['steps'] as List? ?? const []))
        if (s is Map) PlayStep.fromJson(s),
    ].whereType<PlayStep>().toList();
    if (id.isEmpty || steps.isEmpty) return null;
    return Playbook(
      id: id,
      name: '${m['name'] ?? ''}'.trim().isEmpty ? id : '${m['name']}'.trim(),
      site: '${m['site'] ?? ''}',
      goal: '${m['goal'] ?? ''}',
      steps: steps,
      runs: (m['runs'] as num?)?.toInt() ?? 0,
      wins: (m['wins'] as num?)?.toInt() ?? 0,
      at: _localIso(m['at']),
    );
  }

  /// Tests: forget everything this session held (the singleton outlives a test).
  @visibleForTesting
  void resetForTest() {
    lastSync = null;
    lastError.value = '';
    SiteSkills.I.onChanged = null;
  }

  /// Skills are already local; nothing to start.
  Future<void> start() async {
    lastSync = DateTime.now();
    lastError.value = '';
  }

  void changed() {}

  void resumed() {}

  Future<void> flush() async {}

  void stop() {
    lastSync = null;
    lastError.value = '';
    SiteSkills.I.onChanged = null;
  }

  Future<bool> syncNow() async {
    lastSync = DateTime.now();
    lastError.value = '';
    return true;
  }
}
