/// Plan 5.2: trust levels instead of switches, and one approval card for every ask.
///
/// A bot starts **New**: it asks before every action that changes something (a tap that sends, an app change, a file
/// it replaces...). Once it is **Trusted** it does routine changes on its own, but it still asks before anything that
/// spends money, sends or posts something to other people, or deletes. Trusted is offered after [promoteAfter]
/// approvals in a row that the owner did not edit. WhatsApp keeps its own explicit rule (every message asks unless the
/// owner trusted that bot for WhatsApp), and a trusted team keeps its own rule too.
class BotTrust {
  static const levelNew = 'new';
  static const levelTrusted = 'trusted';
  static const promoteAfter = 10;

  static const labels = {levelNew: 'Asks first', levelTrusted: 'On its own'};
  static const blurbs = {
    levelNew: 'Checks with you in words before money, sending as you, deleting or a big change.',
    levelTrusted: 'Does everyday work without checking. Asks in words only before money or deleting.',
  };

  static final _money = RegExp(
      r'\b(pay|pays|paid|payment|buy|purchase|order|checkout|check out|place order|charge|refund|invoice|transfer|donate|subscribe|subscription|book|booking|tip|wallet|send money)\b',
      caseSensitive: false);
  static final _send = RegExp(
      r'\b(confirm|send|sends|sent|email|e-mail|mail|message|reply|respond|post|posts|publish|tweet|share|submit|apply|comment|invite|forward|dm|text|sms|call|announce|upload)\b',
      caseSensitive: false);
  static final _delete = RegExp(r'\b(delete|deletes|remove|erase|destroy|trash|wipe|drop|archive|cancel|unsubscribe|rm|rmdir|shred|kill)\b',
      caseSensitive: false);

  /// What kind of action this is: money | send | delete | change. [text] is what the action says about itself (the
  /// card's title and details, a tapped button's label, the tool name with underscores as spaces).
  static String kindOf(String tool, String text, {bool destructive = false}) {
    final t = '${tool.replaceAll(RegExp(r'[_\-]+'), ' ')} $text';
    if (_money.hasMatch(t)) return 'money';
    if (destructive || tool == 'delete_file' || _delete.hasMatch(t)) return 'delete';
    if (tool == 'email_send' || tool == 'whatsapp' || _send.hasMatch(t)) return 'send';
    return 'change';
  }

  /// Does this level still ask before an action of [kind]? New asks for everything; Trusted only for money,
  /// sending and deleting.
  static bool needsAsk(String level, String kind) => level != levelTrusted || kind != 'change';

  /// The clean-approval count after the owner answered one ask: an approval without edits adds one, an edit (or
  /// "change it first") starts over, "Not now" leaves it as it was.
  static int afterAnswer(int clean, {required bool approved, required bool edited}) {
    if (edited) return 0;
    return approved ? clean + 1 : clean;
  }

  /// Offer Trusted now? Only to a New bot that reached [offerAt] clean approvals.
  static bool shouldOffer(String level, int clean, int offerAt) => level != levelTrusted && clean >= offerAt;

  /// "Not yet": ask again after another [promoteAfter] clean approvals.
  static int snooze(int clean) => clean + promoteAfter;
}
