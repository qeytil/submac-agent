import 'package:uuid/uuid.dart';

import 'local_store.dart';

class MemoryFact {
  final String id;
  String fact;
  final DateTime createdAt;
  MemoryFact({required this.id, required this.fact, required this.createdAt});

  Map<String, dynamic> toJson() => {'id': id, 'fact': fact, 'created_at': createdAt.toUtc().toIso8601String()};

  factory MemoryFact.fromJson(Map<String, dynamic> j) => MemoryFact(
        id: (j['id'] ?? const Uuid().v4()).toString(),
        fact: (j['fact'] ?? '').toString(),
        createdAt: DateTime.tryParse((j['created_at'] ?? '').toString())?.toLocal() ?? DateTime.now(),
      );
}

/// Facts the user asked Telesia to remember. They stay on this phone, in [LocalStore], and are never uploaded.
class MemoryStore {
  MemoryStore(this.local);
  final LocalStore local;
  List<MemoryFact> facts = [];

  static const List<Map<String, dynamic>> definitions = [
    {
      'type': 'function',
      'function': {
        'name': 'remember',
        'description': 'Save a lasting fact about the user so you remember it in future chats '
            '(name, family, preferences, goals, important dates). Only save what the user would want kept. '
            'Write it as one short sentence in the third person, e.g. "Prefers short answers in Somali."',
        'parameters': {
          'type': 'object',
          'properties': {
            'fact': {'type': 'string'},
          },
          'required': ['fact'],
        },
      },
    },
    {
      'type': 'function',
      'function': {
        'name': 'forget',
        'description': 'Remove saved memories that match some words, when the user asks you to forget something '
            'or a fact is no longer true.',
        'parameters': {
          'type': 'object',
          'properties': {
            'match': {'type': 'string', 'description': 'Words that appear in the memory to remove.'},
          },
          'required': ['match'],
        },
      },
    },
    {
      'type': 'function',
      'function': {
        'name': 'list_memories',
        'description': 'List everything you currently remember about the user.',
        'parameters': {'type': 'object', 'properties': {}, 'required': []},
      },
    },
  ];

  static const names = {'remember', 'forget', 'list_memories'};

  void loadLocal() {
    facts = [for (final j in local.memories) MemoryFact.fromJson(j)];
  }

  void _saveLocal() => local.memories = [for (final f in facts) f.toJson()];

  /// Sign-out: the facts leave this phone.
  void forgetDevice() {
    facts = [];
    _saveLocal();
  }

  /// Kept for saved data and callers from the account version: nothing is ever pending an upload now.
  static List<MemoryFact> pendingUploads(List<MemoryFact> here, Set<String> remoteIds,
          {required String owner, required String uid}) =>
      const [];

  /// Everything is already saved on this phone.
  Future<void> sync() async => _saveLocal();

  Future<MemoryFact> add(String fact) async {
    final f = MemoryFact(id: const Uuid().v4(), fact: fact.trim(), createdAt: DateTime.now());
    facts.add(f);
    _saveLocal();
    return f;
  }

  Future<void> update(MemoryFact f, String text) async {
    f.fact = text.trim();
    _saveLocal();
  }

  Future<void> remove(MemoryFact f) async {
    facts.removeWhere((e) => e.id == f.id);
    _saveLocal();
  }

  Future<void> clear() async {
    facts.clear();
    _saveLocal();
  }

  Future<String> execute(String name, Map<String, dynamic> args) async {
    switch (name) {
      case 'remember':
        final fact = (args['fact'] ?? '').toString().trim();
        if (fact.isEmpty) return 'Error: nothing to remember.';
        if (facts.any((f) => f.fact.toLowerCase() == fact.toLowerCase())) return 'Already remembered: $fact';
        await add(fact);
        return 'Remembered: $fact';
      case 'forget':
        final m = (args['match'] ?? '').toString().toLowerCase().trim();
        if (m.isEmpty) return 'Error: say what to forget.';
        final hits = facts.where((f) => f.fact.toLowerCase().contains(m)).toList();
        if (hits.isEmpty) return 'Nothing saved matches "$m".';
        for (final f in hits) {
          await remove(f);
        }
        return 'Forgot ${hits.length}: ${hits.map((e) => e.fact).join(' | ')}';
      case 'list_memories':
        if (facts.isEmpty) return 'No memories saved yet.';
        return facts.map((e) => '- ${e.fact}').join('\n');
    }
    return 'Error: unknown memory tool';
  }

  String promptSection() {
    final sb = StringBuffer()
      ..writeln('# Memory')
      ..writeln('You can remember lasting facts with the remember tool and remove them with forget. '
          'Save a fact when the user shares something about themselves that will help later, or asks you to remember. '
          'Do not save passwords, card numbers or one-off details. Tell the user briefly when you save or forget something.');
    if (facts.isNotEmpty) {
      sb.writeln('What you remember about the user:');
      // At most 40 lines every step (the first 10 saved, usually who they are, and the newest 30); list_memories finds the rest.
      final shown = facts.length <= 40 ? facts : [...facts.take(10), ...facts.skip(facts.length - 30)];
      for (final f in shown) {
        sb.writeln('- ${f.fact}');
      }
      if (facts.length > 40) sb.writeln('(${facts.length - 40} older facts not shown: list_memories finds them.)');
    }
    return sb.toString();
  }
}
