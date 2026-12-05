import 'dart:convert';

import 'byok.dart';
import 'llm_client.dart';
import 'byok_fetch.dart';
import '../models.dart' show ModelRef, ToolCall;

/// Where a browser task thinks (owner 2026-11-07). The digital-people feature is gone, so every browser task runs on
/// Telesia's model; this stays the one place a browser task's model is decided (and the BYOK step helper).
class BotBrowserModel {
  const BotBrowserModel._(this.byok, this.telesia, this.note);

  final ByokPick? byok;
  final ModelRef? telesia;

  /// Why the bot's own model was not used ('' when it was, or there is no bot).
  final String note;

  bool get onOwnModel => byok != null;

  /// A model with screenshots: a BYOK model marked as text-only gets the page text alone.
  bool get sees => byok == null || byok!.model.vision != false;

  static BotBrowserModel of(ModelRef telesiaRef) => BotBrowserModel._(null, telesiaRef, '');

  /// [messages] with picture parts taken out (a text-only model gets the page text alone).
  static List<Map<String, dynamic>> withoutImages(List<Map<String, dynamic>> messages) => [
        for (final m in messages)
          if (m['content'] is List)
            {
              ...m,
              'content': [
                for (final p in m['content'] as List)
                  if (!(p is Map && (p['type'] == 'image_url' || p['type'] == 'image'))) p
              ]
            }
          else
            m
      ];

  /// Tests: the BYOK step call.
  static Future<LlmResult> Function(ByokPick pick, List<Map<String, dynamic>> messages, List<Map<String, dynamic>> tools)? stepOverride;

  /// [maxTokens] within what the model can write (its listed output limit; Anthropic needs a value it accepts).
  static int? capFor(ByokPick pick, int? maxTokens) {
    if (maxTokens == null) return null;
    final out = pick.model.output;
    if (out != null && out > 0) return out < maxTokens ? out : maxTokens;
    return maxTokens;
  }

  /// One browser step on the owner's own provider. Throws [LlmException] on a provider error (the task ends with it).
  static Future<LlmResult> byokStep(ByokPick pick, List<Map<String, dynamic>> messages, List<Map<String, dynamic>> tools) async {
    final o = stepOverride;
    if (o != null) return o(pick, messages, tools);
    final st = ByokStore.I;
    try {
      final a = await ByokFetch.I.toolChat(pick.provider, st.activeSecret(pick.provider), pick.model.id, messages, tools,
          maxTokens: capFor(pick, 4096));
      return LlmResult(a.text, [for (final c in a.calls) ToolCall(id: c['id']!, name: c['name']!, arguments: c['arguments']!, extra: c['extra'] == null ? null : jsonDecode(c['extra']!) as Map<String, dynamic>)], a.finish,
          a.tokens, a.tokensIn, a.tokensOut);
    } on ByokError catch (e) {
      await st.rotateAfter(pick.provider.id, e.message).catchError((Object _) => null);
      throw LlmException(e.message, status: e.status);
    }
  }
}
