// Phone/system glue: notifications, app visibility, after-task work, phone access.
// Split out of app_state.dart (no behaviour change). Fields stay on AppState.
part of '../app_state.dart';

extension AppStateSystem on AppState {
  Future<void> _initSystem() async {
    try {
      await Projects.I.init();
    } catch (_) {}
    notifyWhenDone = local.prefs.getBool('notifyWhenDone') ?? true;
    // Easy mode was removed (plan 5.3): the normal app is the simple one.
    replyLanguage = local.prefs.getString('replyLanguage') ?? 'auto';
    final b = SystemBridge.I;
    b.onWake = (_) => liveCtl.onWake();
    b.onOverlay = liveCtl.onOverlay;
    b.onNotificationTap = _onNotificationTap;
    // Alarms wait until the scheduled tasks are loaded (AlarmGate): Android hands an alarm over the moment Dart
    // listens, which used to be before Scheduler had loaded, so the task was dropped.
    b.onAlarm = (id) => _alarmGate.run(() => _onAlarm(id));
    // The engine makes the model calls and consumes its replies; the native proxy passes their bots'-share header on.
    b.onBackgroundShare = Cloud.noteBackgroundShare;
    // A reply typed in a notification can be what started Telesia (closed): it waits, like an alarm, until the
    // chats are loaded (it used to find no chat yet and was dropped).
    b.onNotifReply = (to, text) => unawaited(_alarmGate.run(() => _notificationReply(to, text)));
    CodeGit.connect = (why) async {
      final r = await requestConnect('GitHub', why: why);
      return r.contains('is connected') || r.contains('already connected');
    };
    // A browser task started by a scheduled run works with the app closed, so it holds the phone awake and lets go
    // only when nothing else is running.
    BrowserJobs.keepAwake = (on) async {
      if (on) {
        await SystemBridge.I.keepAlive(true, text: 'Working on your browser task');
      } else if (!runs.any((r) => !r.side)) {
        await SystemBridge.I.keepAlive(false);
      }
    };
    b.onPhoneStop = () {
      for (final r in runs.where((r) => r.phone).toList()) {
        stopRun(r);
      }
      TaskBubble.I.stopAll();
    };
    Scheduler.I.runTask = (t) async {
      const quiet = '\n\n[Scheduled run: the user is not watching]\n'
          'Do the task fully on your own: no say, no questions, no confirmations you can avoid. '
          'Your final reply is ONE plain line, under 100 characters, that gives the result itself, the way it should read in the '
          'notification bar: no greeting, no title, no "Here is", no cards, no lists. '
          'Examples: "Rain from 3 pm, 24°C. Take an umbrella." / "Dollar at 1 USD = 27,500 SOS, up 0.4% since yesterday." / '
          '"2 new emails from Amina about the invoice." If the task failed, one line on why.';
      final prompt = t.watch
          ? '${t.task}\n\n[Watcher check] Only report what is new or changed since last time. '
              'Last time you found: ${t.last.isEmpty ? '(this is the first check, so report what you find)' : t.last}\n'
              'If nothing important is new, reply with exactly NO_CHANGE and nothing else.$quiet'
          : '${t.task}$quiet';
      // Every run of the same task goes into one chat, so the sidebar never fills up with repeats.
      String? reuse;
      if (t.convId.isNotEmpty && conversations.any((c) => c.id == t.convId)) {
        if (_lists[t.convId] == null) {
          try {
            _lists[t.convId] = await repo.listMessages(t.convId);
          } catch (_) {}
        }
        if (_lists[t.convId] != null) reuse = t.convId;
      }
      final err = await startBackgroundTask(prompt,
          reuseConvId: reuse,
          ownChatTitle: reuse == null ? '${t.watch ? 'Watching' : 'Scheduled'}: ${_shortTitle(t.task)}' : null,
          scheduled: true,
          onDone: t.watch ? (reply) => Scheduler.I.setLast(t.id, reply) : null);
      if (err == null && reuse == null && lastOwnConvId != null) await Scheduler.I.setConv(t.id, lastOwnConvId!);
      if (err != null) {
        await b.notify(id: t.id.hashCode & 0x7ffffff, title: '', body: 'Couldn’t run “${_shortTitle(t.task)}”: $err', kind: 'scheduled');
        await b.keepAlive(false);
      }
    };
    await b.init();
    // Started by an alarm or a restart with no screen: nothing is on screen, so a result notifies (2026-11-05).
    // The screen's lifecycle sets this right once it opens.
    if (await _startedHeadless()) {
      headless = true;
      appVisible = false;
    }
    // The floating task bubble; nothing can be driving the screen yet, so clear any badge left from before.
    TaskBubble.I.attach(this);
    TaskBubble.I.reset();
    // Speed: these don't depend on each other, so they start together.
    final sideInits = Future.wait<void>([
      SystemTools.refreshPerms().catchError((_) {}),
      WakeWord.I.init().catchError((_) {}),
      Scheduler.I.init(uid: repo.userId).catchError((_) {}),
    ]);
    try {
      await WhatsAppTools.init();
      await SkillLibrary.I.init();
    } catch (_) {}
    await sideInits;
    // Ask for Android's notification permission once, on our own (not through Firebase, which may never start):
    // every "done" notice is dropped silently without it.
    unawaited(_ensureNotifPermission());
    TelegramBridge.I.onMessage = _telegramAsk;
    await TelegramBridge.I.init().timeout(const Duration(seconds: 10)).catchError((_) {});
    final p = await b.takeLaunchPayload();
    if (p != null) _onNotificationTap(p);
  }

  /// True when no screen started this engine: Flutter has no lifecycle state yet and Android says Telesia is not in
  /// front (an alarm, a restart or a push started it).
  Future<bool> _startedHeadless() async {
    if (!SystemBridge.I.supported) return false;
    try {
      final life = WidgetsBinding.instance.lifecycleState;
      if (life != null && life != AppLifecycleState.detached) return false;
      return !await SystemBridge.I.isForeground();
    } catch (_) {
      return false;
    }
  }

  /// One alarm, once Telesia is ready (see AlarmGate).
  Future<void> _onAlarm(String id) async {
    if (id == 'rearm') {
      // The phone restarted: starting up has already re-armed every alarm (BootReceiver starts Telesia through this
      // alarm so its foreground service keeps it alive while it does).
      if (!runs.any((r) => !r.side)) await SystemBridge.I.keepAlive(false);
      return;
    }
    await Scheduler.I.fire(id);
  }

  @visibleForTesting
  Future<void> onAlarmForTest(String id) => _alarmGate.run(() => _onAlarm(id));

  @visibleForTesting
  void openAlarmGateForTest() => _alarmGate.open();

  void _onNotificationTap(String payload) {
    if (payload == 'inbox' || payload.startsWith('inbox/')) {
      if (payload.startsWith('inbox')) unawaited(Inbox.I.refresh());
      openRequest.value = null;
      openRequest.value = payload;
      return;
    }
    if (payload.startsWith('conv/')) {
      unawaited(openConversation(payload.substring(5)));
    } else if (payload == 'live') {
      liveCtl.openScreen?.call();
    } else if (payload == 'widget/ask' || payload == 'widget/scan') {
      if (payload == 'widget/ask') newChat();
      widgetAction.value = null;
      widgetAction.value = payload.substring(7);
    } else if (payload.startsWith('settings/wake') || payload.startsWith('wake/')) {
      openSystemSettings?.call();
    }
  }

  /// The app moved to/from the background.
  Future<void> setAppVisible(bool v) async {
    appVisible = v;
    TaskBubble.I.visibilityChanged();
    if (v) {
      await SystemTools.refreshPerms();
      await SystemBridge.I.keepAlive(false);
      // Back in the app: the results are on screen, so old "done" notifications go away.
      unawaited(SystemBridge.I.clearTaskNotifications());
      if (repo.backupWaiting) unawaited(repo.sync());
      _notify();
      return;
    }
    unawaited(repo.flush());
    await liveCtl.onAppHidden();
    // Keep tasks running with the app closed.
    if (runs.any((r) => !r.side)) {
      await SystemBridge.I.keepAlive(true, text: 'Working on your task');
    } else if (TelegramBridge.I.on && TelegramBridge.I.paired) {
      await SystemBridge.I.keepAlive(true, text: 'Answering you on Telegram');
    }
  }


  /// Asks for Android's notification permission once (Android 13+) when it is off but still askable, a moment after
  /// the app opens. Without it Android drops every notification silently; this no longer depends on Firebase.
  Future<void> _ensureNotifPermission() async {
    try {
      final st = await Permission.notification.status;
      if (st.isGranted || st.isPermanentlyDenied) return;
      if (local.prefs.getBool('notif_perm_asked_v1') == true) return;
      await Future.delayed(const Duration(seconds: 3));
      if (!appVisible) return;
      await local.prefs.setBool('notif_perm_asked_v1', true);
      await Permission.notification.request();
    } catch (_) {}
  }

  Future<void> refreshPhoneAccess() async {
    phoneAccess = await DeviceAccess.isGranted();
    _notify();
  }

  Future<bool> requestPhoneAccess() async {
    phoneAccess = await DeviceAccess.request();
    _notify();
    return phoneAccess;
  }

  String get firstName {
    final e = repo.email ?? '';
    if (e.isEmpty) return '';
    final raw = e.split('@').first.split(RegExp(r'[._\-+0-9]')).firstWhere((x) => x.isNotEmpty, orElse: () => '');
    if (raw.isEmpty || raw.length > 14) return '';
    return raw[0].toUpperCase() + raw.substring(1).toLowerCase();
  }

  Future<void> saveCustomInstructions(String about, String how) async {
    aboutYou = about;
    howToRespond = how;
    _notify();
    await repo.saveSettings({'about_you': about, 'how_to_respond': how});
  }

  /// Earlier versions let people paste their own AI keys. Those are wiped from the phone once, for good.
  Future<void> _forgetOldModelSetup() async {
    // v2: also drops the single-model leftovers (thinking, showSteps, maxSteps, easyMode).
    if (local.prefs.getBool('cloudOnlyV2') == true) return;
    try {
      await local.forgetModelSetup();
    } catch (_) {}
    await local.prefs.setBool('cloudOnlyV2', true);
  }
}
