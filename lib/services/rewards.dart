import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Rewards and invites belonged to the Telesia account. This offline build has no account, so there is nothing to
/// claim or fetch; the class keeps its shape for the screens that still ask.
class Rewards {
  Rewards._();
  static final I = Rewards._();

  static const _refKey = 'reward_pending_ref';
  static const _refSrcKey = 'reward_pending_src';
  static const _codeKey = 'reward_my_code';
  static const _deviceKey = 'bot_sync_device';

  /// What the server last said (always null here).
  final state = ValueNotifier<RewardState?>(null);

  SharedPreferences? _p;
  String _device = '';

  Future<SharedPreferences> _prefs() async => _p ??= await SharedPreferences.getInstance();

  /// This phone's install id (made once).
  Future<String> deviceId() async {
    if (_device.isNotEmpty) return _device;
    final p = await _prefs();
    _device = p.getString(_deviceKey) ?? '';
    if (_device.isEmpty) {
      final r = math.Random.secure();
      _device = List.generate(16, (_) => r.nextInt(16).toRadixString(16)).join();
      await p.setString(_deviceKey, _device);
    }
    return _device;
  }

  /// My invite code (always null here).
  String? get myCode => null;

  /// Call once at startup.
  Future<void> init() async {}

  /// A referral code from a link: kept on the phone, never sent anywhere.
  Future<void> setRef(String code, {String source = 'link', bool replace = false, bool claimNow = true}) async {
    final clean = code.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    if (clean.length < 6 || clean.length > 12) return;
    final p = await _prefs();
    if (!replace && (p.getString(_refKey) ?? '').isNotEmpty) return;
    await p.setString(_refKey, clean);
    await p.setString(_refSrcKey, source);
  }

  Future<void> onSignedIn() async {}

  /// No account to claim against.
  Future<String?> claimPending() async => 'offline';

  /// Nothing to fetch.
  Future<void> refresh() async {}

  /// No invite link without an account.
  Future<String?> inviteLink() async => null;

  static String linkFor(String code) => 'https://telesia.site/download?ref=$code';

  /// The public page of a bot, kept for sharing text. It is only a string, never a network call.
  String botLink(String key) => 'https://telesia.site/b/${Uri.encodeComponent(key)}';

  /// The text people share to invite a friend.
  static String inviteText(String link, String code) =>
      'I use Telesia, an AI agent with bots that work for me. Get it here: $link\nWhen you sign up, use my invite code $code.';
}

class ActiveReward {
  final String kind; // referral | creator | admin_grant
  final int amount;
  final DateTime? expiresAt;
  final String? note;
  const ActiveReward(this.kind, this.amount, this.expiresAt, this.note);
}

class RewardState {
  final int bonus;
  final int cap;
  final int base;
  final int joined;
  final int hires;
  final String? inviteCode;
  final String? inviteLink;
  final bool enabled;
  final int referralTokens, referralDays, creatorTokens, creatorDays;
  final int activeReferral, activeCreator, activeGrant;
  final List<ActiveReward> rewards;

  const RewardState({
    this.bonus = 0,
    this.cap = 0,
    this.base = 0,
    this.joined = 0,
    this.hires = 0,
    this.inviteCode,
    this.inviteLink,
    this.enabled = true,
    this.referralTokens = 30000,
    this.referralDays = 7,
    this.creatorTokens = 30000,
    this.creatorDays = 7,
    this.activeReferral = 0,
    this.activeCreator = 0,
    this.activeGrant = 0,
    this.rewards = const [],
  });

  static int _n(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;

  factory RewardState.fromJson(Map<String, dynamic> j) {
    final a = j['active'] is Map ? Map<String, dynamic>.from(j['active'] as Map) : const <String, dynamic>{};
    return RewardState(
      bonus: _n(j['bonus']),
      cap: _n(j['cap']),
      base: _n(j['base']),
      joined: _n(j['joined']),
      hires: _n(j['hires']),
      inviteCode: j['invite_code'] as String?,
      inviteLink: j['invite_link'] as String?,
      enabled: j['enabled'] != false,
      referralTokens: _n(j['referral_tokens']),
      referralDays: _n(j['referral_days']),
      creatorTokens: _n(j['creator_tokens']),
      creatorDays: _n(j['creator_days']),
      activeReferral: _n(a['referral']),
      activeCreator: _n(a['creator']),
      activeGrant: _n(a['admin_grant']),
      rewards: [
        for (final r in (j['rewards'] as List? ?? const []))
          if (r is Map)
            ActiveReward('${r['kind']}', _n(r['amount']), DateTime.tryParse('${r['expires_at'] ?? ''}'), r['note'] as String?),
      ],
    );
  }

  /// "50k" / "1.2M" / "800".
  static String short(int n) {
    if (n >= 1000000) return '${(n / 1000000).toStringAsFixed(n % 1000000 == 0 ? 0 : 1)}M';
    if (n >= 1000) return '${(n / 1000).floor()}k';
    return '$n';
  }

  /// "+60k today from 1 join and 2 hires", or null when there is no bonus today.
  String? get line {
    if (bonus <= 0) return null;
    final parts = <String>[
      if (activeReferral > 0) '$activeReferral ${activeReferral == 1 ? 'friend who joined' : 'friends who joined'}',
      if (activeGrant > 0) activeGrant == 1 ? 'a gift from Telesia' : '$activeGrant gifts from Telesia',
    ];
    return '+${short(bonus)} today from ${parts.isEmpty ? 'rewards' : _join(parts)}';
  }

  /// What one invite earns, in plain words.
  String get offer => 'Each friend who joins with your link gives you +${short(referralTokens)} a day for $referralDays days.';

  static String _join(List<String> p) => p.length == 1 ? p.first : '${p.sublist(0, p.length - 1).join(', ')} and ${p.last}';
}
