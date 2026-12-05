// Notifications that say who it is from and what came of the work (owner 2026-11-05, docs/notifications.md).
// Agent (Telesia's own chats and scheduled tasks), Bots (a bot's private chat) and Teams (a team chat) each have their
// own channel, title and look; the line while work runs is on the silent Background work channel (TaskService).
part of '../app_state.dart';

extension AppStateNotifications on AppState {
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

  /// A run ended that someone away from the screen is waiting on: Telesia's own scheduled task, or an answer to a
  /// reply typed in a notification.
  void _notifyRunEnd(String convId, List<ChatMessage> list, AgentRun run, {required bool scheduled, required bool fromNote}) {
    if (run.cancelled) return;
    // Every finished task reports (owner 2026-12-04): the only suppression is when the user is looking at that exact
    // chat right now. The "Tell me when done" switch no longer gates this.
    if (appVisible && currentId == convId) return;
    final reply = OcRunEnd.replyOf(list, run.wrote);
    final failed = reply.isEmpty && list.any((m) => run.wrote.contains(m.id) && (m.error?.isNotEmpty ?? false));
    final title = conversations.where((c) => c.id == convId).firstOrNull?.title ?? '';
    unawaited(_notifyAgent(convId, reply, task: title.replaceFirst(RegExp(r'^(Scheduled|Watching):\s*'), ''), failed: failed));
  }

  /// A reply typed in a notification: it is sent as a message in that chat and its answer comes back as a
  /// notification when the run ends (owner 2026-11-05). Only `conv/` payloads carry a chat now.
  Future<void> _notificationReply(String to, String text) async {
    final t = text.trim();
    if (t.isEmpty) return;
    final r = NotifRoute.parse(to);
    if (r == null) return;
    final convId = r.id;
    var list = _lists[convId];
    if (list == null) {
      if (convId == currentId) {
        list = messages;
      } else {
        try {
          list = await repo.listMessages(convId);
        } catch (_) {
          return;
        }
      }
      _lists[convId] = list;
    }
    final m = ChatMessage(id: _uuid.v4(), role: 'user', content: t);
    list.add(m);
    try {
      await repo.insertMessage(convId, m);
    } catch (_) {}
    _notifReplyConvs.add(convId);
    unawaited(SystemBridge.I.keepAlive(true, text: 'Telesia · Your reply'));
    unawaited(_runAgent(convId));
  }

  @visibleForTesting
  void notifyRunEndForTest(String convId, List<ChatMessage> list, AgentRun run, {bool scheduled = false, bool fromNote = false}) =>
      _notifyRunEnd(convId, list, run, scheduled: scheduled, fromNote: fromNote);

  @visibleForTesting
  void ocRunEndedForTest(String convId, List<ChatMessage> list, AgentRun run) => _ocRunEnded(convId, list, run);

  @visibleForTesting
  Set<String> get scheduledConvsForTest => _scheduledConvs;

  @visibleForTesting
  Future<void> notificationReplyForTest(String to, String text) => _notificationReply(to, text);
}
