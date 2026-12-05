// The chat's agent: opencode, on the phone (owner, 2026-11-02: "delete the old agent ... just use opencode and our
// chat ui, not our telesia instructions and system prompt and output style; we customize the behaviour later").
//
// Telesia's own step loop, system prompt, reply format and guards are gone. A chat message goes to the chat's opencode
// session as it is; opencode answers with its own prompts and tools, and the reply is shown in Telesia's chat:
// text parts become Telesia's reply, tool parts become steps (a tool call and its result).
part of '../app_state.dart';

extension AppStateAgentRunner on AppState {
  // Lives as long as the app: one listener for every chat.
  // ignore: cancel_subscriptions
  static StreamSubscription<Map<String, dynamic>>? _ocAskSub;

  /// Which chat (or team member) an MCP call belongs to, matched on the tool and its arguments (see McpRoutes).
  static final McpRoutes _routes = McpRoutes();

  /// One driver of the phone's screen at a time among chats.
  static final ScreenLease screen = ScreenLease();

  /// The sessions of every opencode turn running now, by route key: the turn's own session and the subagent sessions
  /// opencode starts under it. A Telesia call from a session in none of them comes from no running turn (see
  /// McpRoutes.watchOrphans) and is refused, never run as another chat.
  static final Map<String, Set<String>> _ocFamilies = {};
  static bool _ocOwned(String session) => _ocFamilies.values.any((f) => f.contains(session));

  /// The opencode turns running now, by route key (a chat id). A Telesia call with no matching part goes to the only
  /// one running, never to the chat on screen.
  static final Set<String> _ocLive = {};

  /// Child session -> parent session (opencode's `task` tool runs subagents in child sessions), so a subagent's
  /// approval card shows in the chat that started it.
  static final Map<String, String> _ocParent = {};

  /// Continuations of a chat whose run hit its step limit, by conversation: bounded, so a task that never
  /// finishes stops continuing instead of waking for ever.
  static final Map<String, int> _contRuns = {};

  /// Telesia's tools offered to opencode through Telesia's MCP server. Layer 1 (owner, 2026-11-02): memory and the
  /// everyday helpers; the browser, the phone and Live come in the next layers. Each call runs through Telesia's own
  /// gate, so a risky one shows Telesia's approval card first.
  List<Map<String, dynamic>> _ocAppTools() => [
        if (memoryEnabled) ...MemoryStore.definitions,
        ...LifeTools.definitions,
        // The app, its outputs, apps and connectors (owner, 2026-11-02).
        SystemTools.settingsTool,
        // Layer 2 and 3 (owner, 2026-11-03): the browser agent for websites, and control of the phone and its apps.
        // Behind "Let it take action", as in the old chat.
        if (agentEnabled) ...[
          // opencode drives the in-app browser directly (owner 2026-11): it owns browser use.
          ...BrowserAgent.definitions,
          for (final d in SystemTools.definitions())
            if ((d['function'] as Map)['name'] != 'app_settings') d,
          ...PhoneTools.definitions,
          WhatsAppTools.definition,
        ],
        AppState.projectsTool,
        ...DocTools.definitions,
        ...DocMaker.definitions,
        ...ModelBridge.definitions,
        ...MediaCoder.definitions,
        // Always findable (owner 2026-11-04, visuals): with no picture model on the server it says so and names the
        // ways that work (an .svg/.html file, code_media, the user's own model).
        AgentTools.imageTool,
        // The user's own AI models (their base URL + key), as the old chat had them: pictures, video, speech.
        ...AiModels.definitions,
        // The user's media providers (Settings > Media models): media_generate, only while one is set up. Found with
        // find_tools like every app tool, never in the per-message listing (owner 2026-11-04).
        ...MediaGen.definitions(MediaProviderStore.I),
        AppState.connectAppTool,
        ...ConnectorCatalog.definitions(),
        ConnectorCatalog.apiCallTool,
        // Every app tool: find_tools searches them, so none is out of reach (2026-11-03: Canva's generate-image and
        // Composio's execute tool were cut by the 8-tool cap the old chat used).
        ..._mcpToolDefs(all: true),
        AppState.addMcpServerTool,
      ];

  /// The Telesia tools the turn [conv] may find and run (see OcToolScope). The owner's chat gets the app's tools only.
  List<Map<String, dynamic>> _mcpTools([String? conv]) => OcToolScope.of(app: _ocAppTools());

  /// A run nobody is watching could not do something without the owner's OK: one notification says what (BgRun,
  /// 2026-11-05).
  Future<void> _bgNeeds(String convId, String what) async {
    final text = BgRun.needs(what);
    try {
      await SystemBridge.I.notify(
          id: 9800 + (convId.hashCode % 90).abs(),
          title: 'Telesia',
          body: text,
          payload: 'conv/$convId',
          kind: 'attention');
    } catch (_) {}
  }

  /// Starts opencode in the background at launch (after sign-in), so the first message does not wait for the engine.
  /// Once the connected apps' tools have loaded, opencode is given the fresh list. Failures stay quiet: the first
  /// message starts the engine again and shows any error there.
  Future<void> warmAgent() async {
    try {
      final oc = OpenCodeEngine.I;
      _ocWire(oc);
      await oc.ensure();
      await ensureMcpTools().catchError((Object _) {});
      await oc.syncMcp();
      // An owner message the daily allowance blocked runs at launch now the engine is up (owner 2026-11-07).
      unawaited(PendingTurns.I.drain());
    } catch (e) {
      debugPrint('opencode warm start: $e');
    }
  }

  /// Gives the engine Telesia's MCP server, and turns opencode's permission and question requests into the ask card.
  void _ocWire(OpenCodeEngine oc) {
    // An owner message the daily allowance blocked runs again once the allowance is back (PendingTurns, 2026-11-07).
    PendingTurns.I.run = runBlockedTurn;
    // New BYOK settings restart the engine only while no turn runs (owner 2026-11-03).
    oc.busy ??= () => _ocLive.isNotEmpty;
    // Two MCP tools only (find, run); the full Telesia set is looked up when a task needs it (TelesiaGateway).
    // Bots leak audit (2026-11-03): the caller is found first, for find_tools as well as run_tool, so each turn finds
    // and runs only its own tools (see _mcpTools), and a call with no route goes to the only turn running or is
    // refused; it no longer runs as the chat on screen (a bot's bot_remember used to land on the open bot's chat, and
    // its approval card in the owner's chat).
    oc.mcp ??= TelesiaMcp(
      // find_tools and run_tool, plus generate_image by name while the server can make pictures (TelesiaGateway.listing).
      tools: () => TelesiaGateway.listing([if (hasImageModel) AgentTools.imageTool]),
      call: (name, args) async {
        final (rn, ra) = name == TelesiaGateway.runName ? TelesiaGateway.inner(args) : (name, args);
        // Several turns at once (the owner's chat, bots, team members side by side): only an exact match routes.
        // With several turns at once the call's own event can come late (busy event stream): wait longer before
        // giving up, since a call with no route is refused ("could not tell which chat", B 2026-11-06).
        final routed = await _routes.take(rn, ra,
            fuzzy: _ocLive.length <= 1, wait: _ocLive.length > 1 ? const Duration(seconds: 5) : const Duration(milliseconds: 1500));
        // A call from a session no running turn owns is refused (McpRoutes.orphan), never run as the only live turn.
        final conv = routed == McpRoutes.orphan ? null : (routed ?? McpRoutes.soleLive(_ocLive));
        final gate = TelesiaGateway(
          tools: () => _mcpTools(conv),
          run: (n, a) async {
            if (conv == null) {
              return 'Error: Telesia could not tell which chat this call came from (several are working). Call it once more.';
            }
            if (n == 'add_mcp_server') return addMcpServerFromChat(a);
            return _runRouted(n, a, conv);
          },
        );
        return gate.call(name, args);
      },
    );
    if (_ocAskSub != null) return;
    final asks = OpenCodeAsks(
      ask: (conv, title, prompt, options) async {
        // A request from a session of no Telesia chat is refused (Deny / skipped): it used to show in whatever chat
        // was open.
        if (conv.isEmpty) return null;
        final r = await askUser(UserAsk(kind: 'text', convId: conv, title: title, prompt: prompt, options: options));
        return r?['answer'];
      },
      permit: oc.replyPermission,
      answer: oc.replyQuestion,
      // A subagent's session asks in the chat of the turn that started it.
      convOf: (s) => McpRoutes.rootConv(s, oc.convOf, _ocParent),
      autopilot: () => FullAccess.I.on,
      // A scheduled task with nobody watching (2026-11-05): answered at once by what the owner already allowed
      // (Full access); anything else is refused and the owner is told.
      unattended: (conv, perm) {
        if (!unattendedRun(conv)) return null;
        return perm.isEmpty ? 'reject' : BgRun.permission(perm: perm, fullAccess: FullAccess.I.on, botLevel: BotTrust.levelNew);
      },
      refused: (conv, title, detail) => unawaited(_bgNeeds(conv, '$title ${detail.split('\n').first}')),
    );
    _ocAskSub = oc.events.listen((e) {
      // Runs before every turn's own listener: tool calls of sessions no running turn owns are marked, so their
      // Telesia call is refused rather than run as another chat.
      _routes.watchOrphans(e, _ocOwned);
      final props = e['properties'];
      if ((e['type'] == 'session.created' || e['type'] == 'session.updated') && props is Map) {
        final info = props['info'];
        if (info is Map && info['parentID'] != null && info['id'] != null) _ocParent['${info['id']}'] = '${info['parentID']}';
      }
      unawaited(asks.handle(e).catchError((Object _) => false));
    });
  }

  /// Runs one opencode turn for the newest user message of [convId]. [side] and [chain] are kept for the callers
  /// (calls): opencode queues a message sent while a reply is still being written, so both run the same way.
  Future<void> _runAgent(String convId, {bool side = false, int chain = 0}) async {
    final list = _lists[convId] ?? messages;
    _lists[convId] = list;
    ChatMessage? lastUser;
    for (final m in list.reversed) {
      if (m.role == 'user') {
        lastUser = m;
        break;
      }
    }
    // One run per chat at a time; a message sent meanwhile is picked up when it ends (see the end of this method).
    if (runs.any((r) => r.convId == convId)) return;
    final run = AgentRun(convId: convId, side: false, title: _shortTitle(lastUser?.content ?? 'Task'));
    runs.add(run);
    // A new turn: the save guard's counts for this chat start again (SaveGuard).
    SaveGuard.I.newTurn(convId);
    _notify();
    final testRun = AppState.debugRunAgent;
    if (testRun != null) {
      try {
        await testRun(this, run);
      } finally {
        runs.remove(run);
        if (!run.finished.isCompleted) run.finished.complete();
        _notify();
      }
      return;
    }
    String? sentId;
    var engineTurn = false;
    // This turn was the owner's own message and it hit the daily allowance (see the error block below).
    var blockedByAllowance = false;
    try {
      if (lastUser == null) return;
      sentId = lastUser.id;
      run.show(RunPhase.starting, RunStatus.starting);
      _notify();
      final oc = OpenCodeEngine.I;
      _ocWire(oc);
      await oc.ensure(turn: true);
      engineTurn = true;
      final session = await oc.sessionFor(convId, title: run.title);
      run.onStop = () => unawaited(oc.abort(session));
      if (run.cancelled) return;
      final turn = OpenCodeTurn(session);
      final shown = <String, ChatMessage>{}; // part id -> the chat row showing it
      final saved = <String>{};
      var done = Completer<void>();
      Future<void> save(ChatMessage m) async {
        if (!saved.add(m.id)) return;
        await _save(convId, m);
      }

      void sync() {
        for (final p in turn.parts.values) {
          // A subagent's words are not the reply: only its steps fold in (the parent `task` step carries its answer).
          if (p.child != null && p.kind != 'tool') continue;
          if (p.kind == 'text' || p.kind == 'reasoning') {
            // The rest of a reply that was cut and continued (owner 2026-11-06): it goes on in the cut reply's row.
            if (p.kind == 'text' && p.continues != null) {
              final root = turn.rootOf(p);
              final rm = shown[root.id];
              if (rm != null) {
                rm.content = turn.chainText(root);
                continue;
              }
            }
            var m = shown[p.id];
            if (m == null) {
              if (p.text.trim().isEmpty) continue;
              // Thinking is its own row (name 'reasoning'), drawn as opencode desktop draws it.
              m = ChatMessage(id: _uuid.v4(), role: 'assistant', streaming: true, name: p.kind == 'reasoning' ? 'reasoning' : null)
                ..animateIn = true;
              shown[p.id] = m;
              list.add(m);
              run.wrote.add(m.id);
            }
            m.content = p.kind == 'text' ? turn.chainText(p) : p.text;
            if (p.finished) m.streaming = false;
          } else {
            // Telesia's own tools come back from opencode as telesia_<name>: shown under their own name.
            var tool = p.tool.startsWith('telesia_') ? p.tool.substring(7) : p.tool;
            var input = p.input;
            // A Telesia tool run through the gateway shows (and routes) as the tool itself.
            if (tool != p.tool && tool == TelesiaGateway.runName) {
              final (n, a) = TelesiaGateway.inner(p.input);
              if (n.isNotEmpty) {
                tool = n;
                input = a;
              }
            }
            var m = shown[p.id];
            if (m == null) {
              m = ChatMessage(
                id: _uuid.v4(),
                role: 'assistant',
                toolCalls: [ToolCall(id: p.callId, name: tool, arguments: jsonEncode(input))],
              );
              shown[p.id] = m;
              list.add(m);
              run.wrote.add(m.id);
              final who = turn.childName(p);
              final what = p.title ?? stepLabel(tool, input);
              run.trail.add(RunStep(who.isEmpty ? what : '$who: $what'));
            } else {
              m.toolCalls = [ToolCall(id: p.callId, name: tool, arguments: jsonEncode(input))];
            }
            if (p.finished && !shown.containsKey('${p.id}:out')) {
              final out = ChatMessage(
                  id: _uuid.v4(), role: 'tool', toolCallId: p.callId, name: tool, content: _clip(p.output ?? ''));
              shown['${p.id}:out'] = out;
              list.add(out);
              run.wrote.add(out.id);
              if (run.trail.isNotEmpty) {
                run.trail.last.ended = DateTime.now();
                run.trail.last.failed = p.status == 'error';
              }
              unawaited(save(m).then((_) => save(out)));
            }
          }
        }
        // The live line: what opencode is doing now (a subagent's step counts as doing).
        OcPart? last;
        for (final p in turn.parts.values) {
          if (p.child == null || p.kind == 'tool') last = p;
        }
        if (turn.retry != null && turn.retry!.isNotEmpty) {
          run.show(RunPhase.retrying, turn.retry!);
        } else if (last != null && last.kind == 'tool' && !last.finished) {
          final who = turn.childName(last);
          final what = last.title ?? stepLabel(last.tool.replaceFirst('telesia_', ''), last.input);
          run.show(RunPhase.tool, who.isEmpty ? what : '$who: $what');
        } else if (turn.reasoning) {
          run.show(RunPhase.thinking, RunStatus.thinking);
        } else if (last != null && last.kind == 'text') {
          run.show(RunPhase.writing, RunStatus.writing);
        }
        // Every streamed word arrives as its own engine event. Rebuilding the whole app on each one made the chat
        // stutter while a reply streamed (and bots' background turns rebuilt the open chat too): batched like the
        // reply's own reveal (bug hunt 2026-11-06). The turn's end still notifies at once.
        _throttledNotify();
      }

      // The allowance lane and model of this turn (owner 2026-11-03, see OcLane): scheduled background work bills to
      // the background lane; the owner's own chats stay foreground.
      final bg = _backgroundLane(convId);
      final laneModel = OcLane.pick(background: bg);
      final guard = OcBgGuard(background: bg, byok: OcLane.isByok(laneModel));
      String? stopped;
      // Telesia's tools may have changed since opencode listed them (an app connected, its tools loaded). Re-listed
      // only while no other turn works (OpenCodeEngine.syncMcp).
      await ensureMcpTools().catchError((Object _) {});
      await oc.syncMcp().catchError((Object _) {});
      // This turn's session and the subagent sessions opencode starts under it: their Telesia calls route here.
      final family = {session};
      _ocLive.add(convId);
      _ocFamilies[convId] = family;
      var seen = DateTime.now();
      final sub = oc.events.listen((e) {
        _routes.watch(e, convId, family);
        if (turn.apply(e)) {
          seen = DateTime.now();
          sync();
        }
        // The engine folded the older part of this chat (its own auto-compaction, or Telesia's before the turn):
        // the quiet line says so and the summary lands as one compact note (owner 2026-11-10).
        if (turn.compacted) unawaited(_ocNoteCompaction(convId, list, turn));
        // Background work stops when the bots' share is refused or the bot's own budget runs out (owner 2026-11-03).
        final why = stopped == null ? guard.check(turn) : null;
        if (why != null) {
          stopped = why;
          unawaited(oc.abort(session));
          if (!done.isCompleted) done.complete();
        }
        if ((turn.done || turn.error != null) && !done.isCompleted) done.complete();
      });
      final began = DateTime.now().subtract(const Duration(seconds: 2));
      try {
        run.show(RunPhase.waiting, RunStatus.waiting);
        _notify();
        final layer = TelesiaStyle.identity;
        // The window is nearly full: fold the older part first, so the user never has to start a new chat
        // (owner 2026-11-10). opencode compacts by itself too; this is the early, visible one.
        await _ocCompactIfFull(convId: convId, run: run, session: session, list: list, model: laneModel);
        // How hard this chat should think (owner 2026-11-11): the engine names the reasoning variants this model
        // really has, so Light takes the weakest of them and Deep the strongest. Auto sends none.
        final variant = await _ocVariant(AppState.thinkingLevel.value, laneModel);
        await oc.prompt(session, await _partsFor(lastUser), system: layer, model: laneModel, variant: variant);
        while (true) {
          final sent = DateTime.now();
          var drops = oc.streamDrops;
          var checked = sent;
          streamLoop:
          while (true) {
            while (!done.isCompleted && !run.cancelled) {
              await Future.any([done.future, Future<void>.delayed(const Duration(seconds: 1))]);
              if (done.isCompleted || run.cancelled) break;
              // The event stream dropped, or nothing changed for a while: ask the engine itself, so a lost stream or a
              // stopped engine never leaves the chat "Working" forever (bug hunt 2026-11-06).
              final now = DateTime.now();
              if (OcWatch.due(now: now, sent: sent, seen: seen, checked: checked, dropped: oc.streamDrops != drops)) {
                checked = now;
                drops = oc.streamDrops;
                if (await oc.recover(turn, since: began)) {
                  sync();
                  if (!done.isCompleted) done.complete();
                }
              }
              // A message the owner sends while this turn works steers it: opencode queues it and the reply
              // carries on with it (owner 2026-11). Without this it only ran as a whole separate turn afterwards.
              if (run.inbox.isNotEmpty) {
                final queued = List<String>.of(run.inbox);
                run.inbox.clear();
                var sentQ = false;
                for (final q in queued) {
                  if (q.trim().isEmpty) continue;
                  await oc.prompt(session, [{'type': 'text', 'text': q}], system: layer, model: laneModel);
                  sentQ = true;
                }
                if (sentQ) {
                  done = Completer<void>();
                  seen = DateTime.now();
                }
              }
            }
            // A message that arrived just as the model finished still steers: drain it here and keep streaming,
            // instead of leaving it unread (it was skipped by the follow-up chain because its id is in [steered]).
            if (!run.cancelled && run.inbox.isNotEmpty) {
              final queued = List<String>.of(run.inbox);
              run.inbox.clear();
              var sentQ = false;
              for (final q in queued) {
                if (q.trim().isEmpty) continue;
                await oc.prompt(session, [{'type': 'text', 'text': q}], system: layer, model: laneModel);
                sentQ = true;
              }
              if (sentQ && !run.cancelled) {
                done = Completer<void>();
                seen = DateTime.now();
                continue streamLoop;
              }
            }
            break;
          }
          // The reply stopped because it ran out of room (finish "length"): opencode ends the turn quietly there, so
          // the reply used to stop mid-sentence. It is continued in the same session (owner 2026-11-06).
          if (run.cancelled || stopped != null || !turn.shouldContinue) break;
          turn.beginContinue();
          done = Completer<void>();
          run.show(RunPhase.writing, RunStatus.writing);
          await oc.prompt(session, [{'type': 'text', 'text': ReplyContinuation.prompt}], system: layer, model: laneModel);
        }
      } finally {
        // How full the window was on this turn's last request: the next turn folds the older part when it is
        // nearly full, instead of running into the wall (owner 2026-11-10).
        AppState.noteContextUsed(convId, turn.contextUsed);
        await sub.cancel();
        _ocLive.remove(convId);
        if (identical(_ocFamilies[convId], family)) _ocFamilies.remove(convId);
        _ocBgStopped(stopped, turn);
        // The background share as the server now counts it, so the next run knows whether to wait for tomorrow.
        if (bg) unawaited(Cloud.refreshStatus());
      }
      for (final m in shown.values) {
        m.streaming = false;
        if (m.role == 'assistant' && m.content.trim().isEmpty && (m.toolCalls?.isEmpty ?? true)) {
          list.remove(m);
          continue;
        }
        if (run.cancelled && m.role == 'assistant' && m.toolCalls == null) m.stopped = true;
      }
      if (!run.cancelled) await _ocShowVisuals(convId, turn, list, shown, run, began);
      for (final m in list.where((m) => shown.containsValue(m)).toList()) {
        await save(m);
      }
      // Still cut after every continuation: say so under the reply instead of leaving it to look finished.
      if (!run.cancelled && turn.leftCut) {
        final note = ChatMessage(id: _uuid.v4(), role: 'assistant', error: ReplyContinuation.cutNote)..animateIn = true;
        list.add(note);
        run.wrote.add(note.id);
      }
      if (turn.error != null && !run.cancelled) {
        // A BYOK key refused or out of quota: the provider's next key takes over for the next turn (owner 2026-11-03).
        if (OcLane.isByok(laneModel)) {
          final next = await ByokStore.I.rotateAfter(laneModel['providerID']!, turn.error);
          if (next != null) turn.error = '${turn.error}\n\nSwitched to $next for the next message.';
        }
        final err = ChatMessage(id: _uuid.v4(), role: 'assistant', error: turn.error)..animateIn = true;
        list.add(err);
        run.wrote.add(err.id);
        // The owner's own message that hit the daily allowance is kept and run when the allowance is back, instead of
        // the intent vanishing (owner 2026-11-07). A bot's background work keeps waiting for its own next wake.
        if (OcLane.isAllowanceText(turn.error)) {
          blockedByAllowance = true; // no point draining right after hitting the wall
          if (!side && !bg) {
            err.error = '${turn.error}\n\n_Saved. I will run this as soon as your allowance refreshes._';
            await PendingTurns.I.add(convId, lastUser.id);
          }
        }
      }
    } catch (e) {
      if (!run.cancelled) {
        run.show(RunPhase.failed, RunStatus.failed);
        // A turn that fails is never invisible (owner 2026-11-08): where it happened and its class, never its text.
        Events.I.log('error', props: {'from': 'turn', 'kind': AppState.failureOf('$e')});
        final err = ChatMessage(id: _uuid.v4(), role: 'assistant', error: '$e')..animateIn = true;
        list.add(err);
        run.wrote.add(err.id);
      }
    } finally {
      if (engineTurn) OpenCodeEngine.I.endTurn();
      screen.release(convId);
      _ocLive.remove(convId);
      runs.remove(run);
      _ocRunEnded(convId, list, run);
      if (!run.finished.isCompleted) run.finished.complete();
      _notify();
      // The allowance may be back: an owner message blocked earlier gets its turn now (owner 2026-11-07). A turn that
      // itself just hit the allowance leaves the waiting ones for a later try.
      if (!run.cancelled && !blockedByAllowance) unawaited(PendingTurns.I.drain());
    }
    // A message the user sent while this turn ran gets its own turn now.
    if (!run.cancelled && sentId != null && chain < 12) {
      final newest = list.lastWhere((m) => m.role == 'user', orElse: () => list.first);
      if (newest.role == 'user' && newest.id != sentId && !run.steered.contains(newest.id)) {
        unawaited(_runAgent(convId, chain: chain + 1));
      }
    }
  }

  /// Runs an owner message a turn could not answer because the account's daily allowance was used up (PendingTurns,
  /// owner 2026-11-07). Settles the waiting entry when it ran, or when the owner already moved on or the message was
  /// answered meanwhile; keeps it for a later try when the allowance is still out or the chat is busy.
  Future<void> runBlockedTurn(String convId, String msgId) async {
    if (runs.any((r) => r.convId == convId)) return; // busy: leave it for the next trigger
    var loaded = _lists[convId];
    if (loaded == null) {
      if (convId == currentId) {
        loaded = messages;
      } else {
        try {
          loaded = await repo.listMessages(convId);
        } catch (_) {
          return; // the chat may load next time
        }
        _lists[convId] = loaded;
      }
    }
    // A final alias: closures below read it, and a reassigned local would lose its non-null promotion there.
    final msgs = loaded;
    final at = msgs.indexWhere((m) => m.id == msgId);
    if (at < 0) {
      await PendingTurns.I.remove(msgId); // the chat or the message is gone: nothing is owed
      return;
    }
    final after = msgs.skip(at + 1);
    // The owner moved on (a newer message carries the thread), or it was answered meanwhile: nothing to run.
    if (after.any((m) => m.role == 'user') || after.any((m) => m.role == 'assistant' && m.error == null)) {
      await PendingTurns.I.remove(msgId);
      return;
    }
    final here = msgs[at];
    final newestUser = msgs.reversed.firstWhere((m) => m.role == 'user', orElse: () => here);
    if (newestUser.id != msgId) {
      await PendingTurns.I.remove(msgId); // a newer message is the one to run
      return;
    }
    final before = msgs.length;
    await _runAgent(convId);
    if (msgs.length == before) return; // nothing ran (another turn held the chat): try later
    final tail = msgs.reversed.firstWhere((m) => m.role == 'assistant', orElse: () => here);
    // Still out of allowance: keep it. Otherwise it ran: the entry is settled.
    if (!OcLane.isAllowanceText(tail.error)) await PendingTurns.I.remove(msgId);
  }

  /// Before a turn: when the chat's window is nearly full, ask the engine to fold the older part into a summary
  /// first. It runs inside the turn, so the quiet line says "Summarizing earlier messages" and the chat never asks
  /// the user to start a new one (owner 2026-11-10).
  Future<void> _ocCompactIfFull(
      {required String convId,
      required AgentRun run,
      required String session,
      required List<ChatMessage> list,
      required Map<String, String> model}) async {
    if (!ChatCompact.due(used: AppState.contextUsedIn(convId), window: ContextWindow.tokens)) return;
    if (AppState.compactedRecently(convId)) return;
    run.show(RunPhase.checking, RunStatus.compacting);
    AppState.compacting.value = CompactLive(convId);
    _notify();
    try {
      if (!await OpenCodeEngine.I.compact(session, model)) return;
      // The engine writes the summary while it works: wait a short, bounded time for its own message.
      for (var i = 0; i < 20; i++) {
        final summary = await OpenCodeEngine.I.summaryOf(session);
        if (summary != null) {
          await _ocWriteCompact(convId, list, summary);
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 600));
      }
    } finally {
      AppState.noteCompacted(convId);
      AppState.compacting.value = null;
      run.show(RunPhase.waiting, RunStatus.waiting);
      _notify();
    }
  }

  /// The engine folded the older part of this chat by itself: the line says so, and the summary lands in the chat
  /// as one quiet compact note — what the user reads when they open the turn's activity (owner 2026-11-10).
  Future<void> _ocNoteCompaction(String convId, List<ChatMessage> list, OpenCodeTurn turn) async {
    final live = AppState.compacting.value;
    if (live?.convId != convId) {
      AppState.compacting.value = CompactLive(convId, turn.summary);
      _notify();
    }
    final summary = turn.summary;
    if (summary == null || turn.summaryMsg == null) return;
    if (!_compacted.add('${turn.session}:${turn.summaryMsg}')) return;
    await _ocWriteCompact(convId, list, summary);
  }

  /// Writes one compact note (the summary of everything up to the newest message) and closes the live line.
  Future<void> _ocWriteCompact(String convId, List<ChatMessage> list, String summary) async {
    final covers = ChatCompact.coversIn(list);
    if (covers != null) {
      final mark = ChatCompact.mark(id: _uuid.v4(), covers: covers, summary: summary);
      list.add(mark);
      await _save(convId, mark);
    }
    AppState.compacting.value = null;
    AppState.noteContextUsed(convId, 0);
    _notify();
  }

  /// One compact note per engine summary, however many times its events arrive.
  static final Set<String> _compacted = {};

  /// The opencode variant for [level] on this turn's model, chosen out of the variants that model really has
  /// (the engine's own list, cached). Auto, or a model that does not think, sends nothing (owner 2026-11-11).
  static Future<String?> _ocVariant(ThinkingLevel level, Map<String, String> model) async {
    if (level == ThinkingLevel.auto) return null;
    final variants = await OpenCodeEngine.I.variantsOf(model['providerID'] ?? '', model['modelID'] ?? '');
    return Thinking.pick(variants, level);
  }

  /// The pictures, drawings, pages and videos the turn made with opencode's own tools (a written .svg, a script's
  /// .png, an .html page) or named in its answer, shown as cards under the answer (owner 2026-11-04: "no visual
  /// output ability, why?"). opencode does not know Telesia's cards, so the chat finds its visuals itself.
  Future<void> _ocShowVisuals(String convId, OpenCodeTurn turn, List<ChatMessage> list, Map<String, ChatMessage> shown, AgentRun run, DateTime began) async {
    try {
      final ws = await AgentTools.workspaceDir();
      final calls = <(String, Map<String, dynamic>)>[];
      final outs = <String>[];
      for (final p in turn.parts.values) {
        if (p.kind != 'tool') continue;
        calls.add((p.tool, p.input));
        if (p.output != null) outs.add(p.output!);
      }
      final answer = list.lastWhere(
          (m) => shown.containsValue(m) && m.role == 'assistant' && m.name == null && (m.toolCalls?.isEmpty ?? true) && m.error == null,
          orElse: () => ChatMessage(id: '', role: 'user'));
      final text = answer.id.isEmpty ? '' : answer.content;
      final cards = TurnVisuals.cardsFor(
        answer: TurnVisuals.liftImages(text),
        workspace: ws,
        calls: calls,
        toolOutputs: outs,
        // Files a script made: the chat skips the bots' and teams' folders, which other turns write to meanwhile.
        made: await TurnVisuals.madeSinceAsync(Directory(ws), began, skip: const {'bots', 'teams'}),
      );
      if (cards.isEmpty) return;
      if (answer.id.isNotEmpty) {
        answer.content = TurnVisuals.attach(answer.content, cards);
        return;
      }
      final m = ChatMessage(id: _uuid.v4(), role: 'assistant', content: cards)..animateIn = true;
      shown['visuals:${m.id}'] = m;
      list.add(m);
      run.wrote.add(m.id);
    } catch (e) {
      debugPrint('turn visuals: $e');
    }
  }

  /// Runs a Telesia tool for the chat [conv] its call came from.
  Future<String> _runRouted(String name, Map<String, dynamic> args, String? conv) async {
    if (ScreenLease.drives(name)) {
      final who = conv ?? currentId ?? '';
      final busy = screen.take(who, label: 'Telesia');
      if (busy != null) return busy;
    }
    return runToolWithApproval(name, args, convId: conv ?? currentId);
  }

  /// A background turn stopped by [OcBgGuard] (owner 2026-11-03). `paused`: the background share is used up today, so
  /// later runs wait for tomorrow (Cloud.markBackgroundPaused) and the turn ends on the allowance message.
  void _ocBgStopped(String? why, OpenCodeTurn turn) {
    if (why == OcBgGuard.paused) {
      Cloud.markBackgroundPaused();
      turn.error = '${AppState.bgPausedText}.';
    } else if (why == OcBgGuard.credit) {
      // The whole daily allowance is used up (bug audit 2026-11-07): one clear line instead of opencode retrying a
      // refused call until the turn times out.
      turn.error = 'You\'ve used today\'s allowance. It refreshes tomorrow.';
    } else if (why == OcBgGuard.stuck) {
      // A provider that keeps refusing (one call was retried 82 times): stop with a line that reads as "busy", so the
      // owner's chat is not left on "retrying".
      turn.error = 'The model provider is busy and kept failing. Nothing you wrote was lost; try again in a few minutes.';
    }
  }

  /// The user's message as opencode parts: its words, then each attachment (a file on the phone as a file part, a
  /// text pulled from a PDF as text).
  /// How much of a text file is put in the message itself; a longer one stays in the workspace for the agent's tools.
  static const int _attachTextCap = 256 * 1024;

  Future<List<Map<String, dynamic>>> _partsFor(ChatMessage m) async {
    final ws = await AgentTools.workspaceDir();
    final parts = <Map<String, dynamic>>[];
    if (m.content.trim().isNotEmpty) parts.add({'type': 'text', 'text': m.content});
    for (final a in m.attachments) {
      final local = a.localPath;
      final abs = (local != null && local.isNotEmpty) ? (local.startsWith('/') ? local : '$ws/$local') : null;
      // Only pictures and PDFs go to the model as a file part. The model providers refuse any other media type, and the
      // whole message failed to send (owner 2026-11-24: a zip or a .md showed an error). Text is carried as words;
      // any other file is named with the workspace path its tools can open.
      final asFile = (a.mime.startsWith('image/') || a.mime == 'application/pdf') && (abs != null || a.bytes != null);
      if (asFile) {
        parts.add(abs != null
            ? {'type': 'file', 'mime': a.mime, 'filename': a.name, 'url': Uri.file(abs).toString()}
            : {'type': 'file', 'mime': a.mime, 'filename': a.name, 'url': 'data:${a.mime};base64,${base64Encode(a.bytes!)}'});
        continue;
      }
      if (a.extractedText != null && a.extractedText!.trim().isNotEmpty) {
        parts.add({'type': 'text', 'text': '${a.name}:\n${a.extractedText}'});
        continue;
      }
      final text = await _fileText(a, abs);
      if (text != null && text.trim().isNotEmpty) {
        parts.add({'type': 'text', 'text': '${a.name}:\n$text'});
      } else {
        final kb = ((a.bytes?.length ?? 0) / 1024).round();
        final where = abs == null ? 'saved on the phone' : 'saved in the workspace at $abs';
        parts.add({
          'type': 'text',
          'text': 'The user attached ${a.name} (${a.mime}${kb > 0 ? ', $kb KB' : ''}), $where. Open it with your tools.'
        });
      }
    }
    if (parts.isEmpty) parts.add({'type': 'text', 'text': m.content});
    return parts;
  }

  /// The words of a small text file (a .md, .csv, source code, ...), or null when it is binary or too big to carry.
  Future<String?> _fileText(Attachment a, String? abs) async {
    if (!a.isText) return null;
    try {
      if (a.bytes != null) {
        if (a.bytes!.length > _attachTextCap) return null;
        return utf8.decode(a.bytes!, allowMalformed: true);
      }
      if (abs != null) {
        final f = File(abs);
        if (!f.existsSync() || f.lengthSync() > _attachTextCap) return null;
        return await f.readAsString();
      }
    } catch (_) {}
    return null;
  }

  /// A run ended: Telesia's scheduled task, or an answer to a notification reply, ends with its own notification.
  void _ocRunEnded(String convId, List<ChatMessage> list, AgentRun run) {
    final scheduled = _scheduledConvs.remove(convId);
    final fromNote = _notifReplyConvs.remove(convId);
    _notifyConvs.remove(convId);
    // The owner is away and waits on this: Telesia's own scheduled task, or an answer to a notification reply. It ends
    // with its own notification: who it is from and a short summary of the result (owner 2026-11-05).
    try {
      _notifyRunEnd(convId, list, run, scheduled: scheduled, fromNote: fromNote);
    } catch (_) {}
    if (!runs.any((r) => !r.side) && !(TelegramBridge.I.on && TelegramBridge.I.paired && !appVisible)) {
      unawaited(SystemBridge.I.keepAlive(false));
    }
    final done = _doneCbs.remove(convId);
    if (done == null || run.cancelled) return;
    final reply = OcRunEnd.replyOf(list, run.wrote);
    if (reply == 'NO_CHANGE' || (reply.contains('NO_CHANGE') && reply.length < 40)) {
      // A watcher found nothing new: stay quiet and leave no clutter behind (as before).
      unawaited(deleteConversation(convId));
      return;
    }
    done(reply);
  }

  String _clip(String s) => s.length <= 8000 ? s : '${s.substring(0, 8000)}\n…';

  /// Runs killed with the app used to resume on the next start; opencode keeps its own sessions, so nothing to do.
  Future<void> resumeKilledRuns() async {}
}
