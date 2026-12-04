// Notifications that say who it is from and what came of the work (owner 2026-11-05, docs/notifications.md).
// Agent (Telesia's own chats and scheduled tasks), Bots (a bot's private chat) and Teams (a team chat) each have their
// own channel, title and look; the line while work runs is on the silent Background work channel (TaskService).
part of '../app_state.dart';

extension AppStateNotifications on AppState {
  /// The notification slot of a bot's messages (one per bot: a new message replaces the last).
  static int botNoteId(Bot b) => 9200 + (b.id.hashCode % 500).abs();

  /// The slot of a team's conversation (one per team).
  static int teamNoteId(Office o) => 9700 + (o.id.hashCode % 200).abs();

  /// The slot of Telesia's own result for a chat.
  static int agentNoteId(String convId) => 9400 + (convId.hashCode % 190).abs();

  /// The notification center's gate: the sender switched off -> nothing at all; quiet hours -> held in the
  /// recent list only; otherwise recorded and posted. Urgent notes (needs your OK, "[needs you]", a missed call)
  /// always come through.
  bool _noteAllowed(NotifFrom from, {required bool urgent, required String title, required String body, required String payload}) {
    final d = NotifCenter.I.decide(from, urgent: urgent);
    if (d == NotifDecision.off) return false;
    // Fire-and-forget: the history write must not delay the notification itself.
    unawaited(NotifCenter.I.record(from: from, title: title, body: body, payload: payload, muted: d == NotifDecision.quiet));
    return d == NotifDecision.show;
  }
  /// A bot's message: its name, its face, a 1-3 line summary of [text] and an inline Reply into its private chat.
  /// [summarize] false: [text] is already one plain line (a missed call, a pause note).
  Future<void> _notifyBot(Bot b, String text, {bool reply = true, bool summarize = true, int? id, bool high = false}) async {
    final body = summarize ? NotifText.summary(text, fallback: text.trim().split('\n').first) : text.trim();
    if (body.isEmpty) return;
    final face = NotifFace.ofBot(b.id, b.name, b.look);
    final title = NotifText.title(NotifFrom.bot, bot: b.name);
    final payload = b.convId.isEmpty ? 'botchat/${b.id}' : 'conv/${b.convId}';
    if (!_noteAllowed(NotifFrom.bot, urgent: high, title: title, body: body, payload: payload)) return;
    await SystemBridge.I.notifyFrom(
        id: id ?? botNoteId(b),
        channel: NotifChannels.bots,
        title: title,
        body: body,
        payload: payload,
        reply: reply && b.convId.isNotEmpty,
        initial: face.initial,
        color: face.color,
        high: high);
  }

  /// Telesia's own result for [convId] ("Telesia", red), with a Reply into that chat. Nothing when the reply says
  /// nothing (a watcher's NO_CHANGE, an empty run).
  Future<void> _notifyAgent(String convId, String reply, {String task = '', bool failed = false}) async {
    final body = failed ? 'Couldn’t finish${task.isEmpty ? ' your task' : ' “${BgRun.title(task, fallback: '')}”'}. Open Telesia to see why.' : NotifText.result(reply, task: task);
    if (body.isEmpty) return;
    const title = 'Telesia';
    final payload = 'conv/$convId';
    if (!_noteAllowed(NotifFrom.agent, urgent: false, title: title, body: body, payload: payload)) return;
    await SystemBridge.I.notifyFrom(
        id: agentNoteId(convId),
        channel: NotifChannels.agent,
        title: title,
        body: body,
        payload: payload,
        reply: true,
        initial: '',
        color: NotifFace.agentAccent);
  }

  /// A team post for the owner: "<Team>" with "<Bot>: message" in the team's conversation. [needs]: a "[needs you]"
  /// post or a question for the owner (pops up, and quiet hours do not hold it). Nothing while the owner looks at
  /// that team.
  Future<void> _officeNotify(Office o, Bot b, String text, {bool needs = false}) async {
    if (appVisible && viewingOffice == o.id) return;
    final body = NotifText.summary(text, max: 200, lines: 2, fallback: text.trim());
    if (body.isEmpty) return;
    final face = NotifFace.ofBot(b.id, b.name, b.look);
    final team = NotifText.title(NotifFrom.team, team: o.name);
    final payload = 'office/${o.id}';
    if (!_noteAllowed(NotifFrom.team, urgent: needs, title: team, body: '${b.name}: $body', payload: payload)) return;
    await SystemBridge.I.notifyTeam(
        id: teamNoteId(o),
        teamId: o.id,
        team: team,
        sender: b.name,
        text: body,
        initial: face.initial,
        color: face.color,
        needs: needs);
  }

  /// A run ended that someone away from the screen is waiting on: Telesia's own scheduled task, or an answer to a
  /// reply typed in a notification (to Telesia or to a bot). Bot wakes report through their own outcome.
  void _notifyRunEnd(String convId, List<ChatMessage> list, AgentRun run, {required bool scheduled, required bool fromNote}) {
    if (run.cancelled) return;
    // The Investigation section reports through its own channel (docs/investigation.md §20): a Solo pass that ends
    // away from the screen leaves a milestone alert that opens the case room, never an ordinary "Telesia" result.
    final caseFor = Cases.I.byConv(convId);
    if (caseFor != null) {
      if (appVisible && currentId == convId) return;
      final caseReply = OcRunEnd.replyOf(list, run.wrote);
      if (caseReply.trim().isNotEmpty) unawaited(CaseNotify.milestone(caseFor, caseReply));
      return;
    }
    // A task the user started also says it is done, when "Notify when done" is on (owner 2026-11-09: long tasks
    // used to finish in silence). Scheduled tasks and notification replies always report.
    if (!scheduled && !fromNote && !notifyWhenDone) return;
    if (appVisible && currentId == convId) return;
    final reply = OcRunEnd.replyOf(list, run.wrote);
    final failed = reply.isEmpty && list.any((m) => run.wrote.contains(m.id) && (m.error?.isNotEmpty ?? false));
    final bot = Bots.I.byConv(convId);
    if (bot != null) {
      if (!fromNote) return;
      final text = BotOutcome.visible(reply);
      if (text.isEmpty) return;
      unawaited(_notifyBot(bot, text));
      return;
    }
    final title = conversations.where((c) => c.id == convId).firstOrNull?.title ?? '';
    unawaited(_notifyAgent(convId, reply, task: title.replaceFirst(RegExp(r'^(Scheduled|Watching):\s*'), ''), failed: failed));
  }

  @visibleForTesting
  void notifyRunEndForTest(String convId, List<ChatMessage> list, AgentRun run, {bool scheduled = false, bool fromNote = false}) =>
      _notifyRunEnd(convId, list, run, scheduled: scheduled, fromNote: fromNote);

  @visibleForTesting
  Future<void> officeNotifyForTest(Office o, Bot b, String text, {bool needs = false}) => _officeNotify(o, b, text, needs: needs);

  @visibleForTesting
  void ocRunEndedForTest(String convId, List<ChatMessage> list, AgentRun run) => _ocRunEnded(convId, list, run);

  @visibleForTesting
  Set<String> get scheduledConvsForTest => _scheduledConvs;

  @visibleForTesting
  Future<void> notificationReplyForTest(String to, String text) => _notificationReply(to, text);
}
