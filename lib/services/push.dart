/// Cloud push (FCM) belonged to the Telesia account. This offline build has no push: tasks keep running with the
/// app closed through the foreground service, and local notifications still work. The class keeps its shape so the
/// rest of the app (and the notification tap route) compiles.
class Push {
  Push._();
  static final I = Push._();

  bool get available => false;

  /// Call once from main(). Never throws.
  Future<void> init() async {}

  /// Payload for a push's data: the chat. Mirrors PushReceiver.kt (kept for the old tap route).
  static String? payloadFor(Map<String, dynamic> data) {
    final inbox = '${data['inbox_id'] ?? ''}'.trim();
    if (inbox.isNotEmpty || data['open'] == 'inbox') return inbox.isEmpty ? 'inbox' : 'inbox/$inbox';
    final chat = '${data['chat_id'] ?? ''}'.trim();
    if (chat.isNotEmpty) return 'conv/$chat';
    return null;
  }

  /// No token to forget.
  Future<void> forget() async {}

  Future<void> dispose() async {}
}
