import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:agent/services/notif_center.dart';
import 'package:agent/services/notif_text.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    NotifCenter.I.resetForTest();
  });

  group('quiet window', () {
    test('overnight window: 22:00 to 07:00', () {
      final at = DateTime(2026, 12, 3, 23, 30);
      expect(NotifCenter.isQuiet(on: true, start: '22:00', end: '07:00', at: at), isTrue);
      final morning = DateTime(2026, 12, 3, 6, 59);
      expect(NotifCenter.isQuiet(on: true, start: '22:00', end: '07:00', at: morning), isTrue);
      final day = DateTime(2026, 12, 3, 12, 0);
      expect(NotifCenter.isQuiet(on: true, start: '22:00', end: '07:00', at: day), isFalse);
      final startMinute = DateTime(2026, 12, 3, 22, 0);
      expect(NotifCenter.isQuiet(on: true, start: '22:00', end: '07:00', at: startMinute), isTrue);
      final endMinute = DateTime(2026, 12, 3, 7, 0);
      expect(NotifCenter.isQuiet(on: true, start: '22:00', end: '07:00', at: endMinute), isFalse);
    });

    test('same-day window: 09:00 to 17:00', () {
      final noon = DateTime(2026, 12, 3, 12, 0);
      expect(NotifCenter.isQuiet(on: true, start: '09:00', end: '17:00', at: noon), isTrue);
      final evening = DateTime(2026, 12, 3, 18, 0);
      expect(NotifCenter.isQuiet(on: true, start: '09:00', end: '17:00', at: evening), isFalse);
    });

    test('off, equal bounds and garbage strings mean nothing is quiet', () {
      final noon = DateTime(2026, 12, 3, 12, 0);
      expect(NotifCenter.isQuiet(on: false, start: '22:00', end: '07:00', at: noon), isFalse);
      expect(NotifCenter.isQuiet(on: true, start: '07:00', end: '07:00', at: noon), isFalse);
      expect(NotifCenter.isQuiet(on: true, start: 'banana', end: '07:00', at: noon), isFalse);
    });

    test('times normalize: "9:5" is "09:05", junk is refused', () {
      expect(NotifCenter.normTime('9:5'), '09:05');
      expect(NotifCenter.normTime(' 07:00 '), '07:00');
      expect(NotifCenter.normTime('24:00'), isNull);
      expect(NotifCenter.normTime('7:60'), isNull);
      expect(NotifCenter.normTime('seven'), isNull);
    });
  });

  group('decide', () {
    test('a muted sender gets nothing, not even the recent list', () async {
      final c = NotifCenter.I;
      await c.load();
      await c.setAllow(NotifFrom.bot, false);
      expect(c.decide(NotifFrom.bot, urgent: false), NotifDecision.off);
      expect(c.decide(NotifFrom.bot, urgent: true), NotifDecision.off);
      expect(c.history, isEmpty);
    });

    test('quiet hours hold a result but never an urgent one', () async {
      final c = NotifCenter.I;
      await c.load();
      await c.setQuietOn(true);
      await c.setQuietTime(start: true, value: '22:00');
      await c.setQuietTime(start: false, value: '07:00');
      final night = DateTime(2026, 12, 3, 23, 0);
      expect(c.decide(NotifFrom.agent, urgent: false, now: night), NotifDecision.quiet);
      expect(c.decide(NotifFrom.agent, urgent: true, now: night), NotifDecision.show);
      expect(c.decide(NotifFrom.agent, urgent: false, now: DateTime(2026, 12, 3, 12, 0)), NotifDecision.show);
    });

    test('each sender can be switched off on its own', () async {
      final c = NotifCenter.I;
      await c.load();
      await c.setAllow(NotifFrom.team, false);
      expect(c.decide(NotifFrom.team, urgent: false), NotifDecision.off);
      expect(c.decide(NotifFrom.bot, urgent: false), NotifDecision.show);
      expect(c.decide(NotifFrom.agent, urgent: false), NotifDecision.show);
    });
  });

  group('recent list', () {
    test('records newest first and caps at 50', () async {
      final c = NotifCenter.I;
      await c.load();
      for (var i = 0; i < 60; i++) {
        await c.record(from: NotifFrom.bot, title: 'Nova', body: 'note $i', payload: 'botchat/b', at: DateTime(2026, 12, 3, 12, i));
      }
      expect(c.history.length, NotifCenter.historyCap);
      expect(c.history.first.body, 'note 59');
      expect(c.history.last.body, 'note 10');
    });

    test('muted notes are remembered so the owner can catch up', () async {
      final c = NotifCenter.I;
      await c.load();
      await c.record(from: NotifFrom.agent, title: 'Telesia', body: 'Done: weather', payload: 'conv/x', muted: true, at: DateTime(2026, 12, 3));
      expect(c.history.single.muted, isTrue);
      expect(c.history.single.body, 'Done: weather');
    });

    test('clear empties it', () async {
      final c = NotifCenter.I;
      await c.load();
      await c.record(from: NotifFrom.agent, title: 'Telesia', body: 'hi', payload: 'conv/x');
      await c.clearHistory();
      expect(c.history, isEmpty);
    });

    test('notes survive a restart through prefs', () async {
      final c = NotifCenter.I;
      await c.load();
      await c.record(from: NotifFrom.team, title: 'Launch', body: 'Nova: done', payload: 'office/o1', at: DateTime(2026, 12, 3, 9, 0));
      final again = NotifCenter.I;
      again.resetForTest();
      await again.load();
      expect(again.history.single.title, 'Launch');
      expect(again.history.single.from, NotifFrom.team);
    });

    test('json roundtrip keeps every field', () {
      final n = NotifNote(at: DateTime(2026, 12, 3, 9, 0), from: NotifFrom.bot, title: 'Nova', body: 'b', payload: 'conv/c', muted: true);
      final back = NotifNote.fromJson(n.toJson());
      expect(back.at, n.at);
      expect(back.from, NotifFrom.bot);
      expect(back.muted, isTrue);
      expect(back.payload, 'conv/c');
    });
  });
}
