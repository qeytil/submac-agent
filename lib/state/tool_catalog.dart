// Which tools each chat, bot and live call gets; recall.
// Split out of app_state.dart (no behaviour change). Fields stay on AppState.
part of '../app_state.dart';

extension AppStateToolCatalog on AppState {
  /// All tools offered to the model for a normal (non-side) reply.
  List<Map<String, dynamic>> _toolList() => [
        // Looking things up works even when "Let it take action" is off.
        ...WebTools.definitions,
        ...SkillLibrary.definitions,
        ...LifeTools.definitions,
        ...CalcTools.definitions,
        ...BizTools.definitions,
        ...HealthTools.definitions,
        ...CodeTools.definitions,
        ...ModelBridge.definitions,
        // Core loop v3: the agent's own tools (tool_make) and the door to make more.
        ...ForgedTools.definitions,
        ...ForgedTools.userDefinitions(),
        ...MediaCoder.definitions,
        // The user's own AI models (their base URL + key, called from the phone).
        ...AiModels.definitions,
        ...MediaGen.definitions(MediaProviderStore.I),
        AppState.sayTool,
        AppState.todoTool,
        // CB-42: an email to write is a draft card in the chat whenever there is no email_send to use: no mail account
        // connected, or "Let it take action" off. The card only prepares the email; its Send button opens the phone's
        // mail app filled in and the user presses send there, so it is offered with actions off too. A real send
        // (email_send) stays behind "Let it take action" and the send approval.
        if (!agentEnabled || ConnectorCatalog.connectedEmails().isEmpty) OutboundGuard.draftToolDef,
        if (memoryEnabled) ...MemoryStore.definitions,
        SystemTools.settingsTool,
        if (agentEnabled) ...[
          // opencode drives the in-app browser directly (owner 2026-11): it owns browser use. Early, so caps never drop it.
          ...BrowserAgent.definitions,
          for (final d in SystemTools.definitions())
            if ((d['function'] as Map)['name'] != 'app_settings') d,
          ...AgentTools.definitions,
          ...PhoneTools.definitions,
          // A transcript of this chat the user can keep or share (owner 2026-12-03).
          ...ChatExport.definitions,
          WhatsAppTools.definition,
          ...DocTools.definitions,
          ...DocMaker.definitions,
          ...ConnectorCatalog.definitions(),
          ConnectorCatalog.apiCallTool,
          ...SetupTools.definitions,
          AppState.askUserTool,
          AppState.connectAppTool,
          AppState.projectsTool,
          ..._mcpToolDefs(),
          // generate_image runs on the server's picture model, or on the user's own image provider when it has none.
          if (hasImageModel || MediaProviderStore.I.has(MediaKind.image)) AgentTools.imageTool,
        ],
      ];

  /// The audio cookbook rides along with code_media only when the chat is about sound (saves tokens on every other step).
  List<Map<String, dynamic>> _toolsFor(String convId) {
    var list = _toolsForRaw(convId);
    final recent = (_lists[convId] ?? const <ChatMessage>[]).reversed.where((m) => m.role == 'user').take(4);
    // The WhatsApp know-how rides along only when the chat is about WhatsApp (saves tokens on every other step).
    if (_waTalk(convId)) {
      list = [
        for (final t in list)
          if ('${(t['function'] as Map?)?['name']}' == WhatsAppTools.tool) WhatsAppTools.withGuide else t,
      ];
    }
    if (!recent.any((m) => AppState._soundHint.hasMatch(m.content))) return list;
    return [
      for (final t in list)
        if ('${(t['function'] as Map?)?['name']}' == 'code_media') MediaCoder.withAudioGuide.first else t,
    ];
  }

  bool _waTalk(String convId) => (_lists[convId] ?? const <ChatMessage>[])
      .reversed
      .where((m) => m.role == 'user')
      .take(4)
      .any((m) => WhatsAppTools.hint.hasMatch(m.content));

  List<Map<String, dynamic>> _toolsForRaw(String convId) => _toolList();

  /// Finds lines matching [query] in facts and loaded chats. Local and free.
  String recall(String query) {
    final words = query.toLowerCase().split(RegExp(r'[^\p{L}\p{N}]+', unicode: true)).where((w) => w.length > 2).toSet();
    if (words.isEmpty) return 'Give a few key words to look for.';
    int score(String t) {
      final l = t.toLowerCase();
      return words.where(l.contains).length;
    }
    final hits = <(int, String)>[];
    void add(String where, String text) {
      final t = text.trim();
      if (t.isEmpty) return;
      final s = score(t);
      if (s > 0) hits.add((s, '[$where] ${AppState._clip(t, 240)}'));
    }
    for (final f in memory.facts) {
      add('fact', f.fact);
    }
    for (final c in conversations.take(60)) {
      final list = _lists[c.id];
      if (score(c.title) > 0) hits.add((score(c.title), '[chat title] ${c.title}'));
      if (list == null) continue;
      final cut = _compactCut(list);
      if (cut != null) add('summary of "${AppState._clip(c.title, 40)}"', cut.$1);
      for (final m in list.reversed.take(200)) {
        if (m.role == 'user' || m.role == 'assistant') {
          add('chat "${AppState._clip(c.title, 40)}"', m.content);
        }
      }
    }
    if (hits.isEmpty) return 'Nothing found for "$query". Ask the user.';
    hits.sort((a, b) => b.$1.compareTo(a.$1));
    final seen = <String>{};
    final out = <String>[];
    for (final h in hits) {
      if (seen.add(h.$2)) out.add(h.$2);
      if (out.length >= 8) break;
    }
    return out.join('\n');
  }

  /// Tools for Live voice: everything chat has. Browser steps run through live_task (the full agent drives them).
  List<Map<String, dynamic>> liveTools() => [
        // Task tools first so the 120-tool Live limit never drops them.
        if (agentEnabled) ...AppState.liveTaskTools,
        AppState.recallTool,
        for (final d in _toolList())
          if (!AppState._liveSkip('${(d['function'] as Map)['name']}')) d,
      ];
}
