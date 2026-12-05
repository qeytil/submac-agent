// Site skills used to follow the account. This offline build keeps them in the phone's own folder and sends
// nothing; these tests cover the small helpers that outlived the account sync.
// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'package:agent/services/browser/skill_sync.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('times from the old account rows are read as UTC, empty values as null', () {
    expect(SkillSync.when('2026-10-31T12:00:00Z'), DateTime.utc(2026, 10, 31, 12));
    expect(SkillSync.when('2026-10-31T12:00:00+00:00'), DateTime.utc(2026, 10, 31, 12));
    expect(SkillSync.when('2026-10-31T12:00:00.123'), isNotNull, reason: 'a local time with no offset');
    expect(SkillSync.when(''), isNull);
    expect(SkillSync.when(null), isNull);
  });

  test('a row with no id or no steps gives no playbook', () {
    expect(SkillSync.playbookOf({'skill_id': 'x', 'steps': const []}), isNull);
    expect(SkillSync.playbookOf({'skill_id': '', 'steps': const [{'do': 'click'}]}), isNull);
    expect(SkillSync.playbookOf({'skill_id': 'x', 'steps': const [{'do': 'click', 't': 'Go'}]}), isNotNull);
  });

  test('starting and syncing are local and instant', () async {
    final s = SkillSync.I;
    s.resetForTest();
    await s.start();
    expect(await s.syncNow(), isTrue);
    expect(s.lastError.value, isEmpty);
    s.stop();
    expect(s.lastSync, isNull);
  });
}
