# Telesia

A free, open-source AI agent that lives on your phone. Bring your own model key (OpenAI, OpenRouter, Groq, Gemini,
DeepSeek, Together, Ollama and any OpenAI-compatible endpoint), connect your own tools, and let it work across your
phone, the web and your files.

- **No account, no cloud, no cost.** The app runs entirely on your phone with the keys you provide. Nothing is sent
  anywhere you did not ask for.
- **Agentic chat.** A ChatGPT-style chat with streaming replies and result cards (plans, drafts, tables, charts,
  documents, images, confirmations). The agent plans, runs tools, and comes back with an answer.
- **MCP tools.** Connect any Model Context Protocol server over Streamable HTTP or SSE, with an optional key header
  or OAuth. Tools appear to the model as `mcp_<server>__<tool>`.
- **Skills.** A shared library of expert playbooks plus your own saved skills. Import a skill from a link.
- **Phone control.** Alarms, timers, calendar, SMS/call drafts, open apps and links, screen taps, OCR, WhatsApp and
  more — every risky action asks first.
- **Live voice.** A real-time voice conversation on your own Gemini key.
- **Private by default.** Keys and settings are stored encrypted on device; chats live on the phone. Optional
  Supabase backup if you configure one.

## Download

Get the latest signed APK from the [releases page](https://github.com/qeytil/submac-agent/releases), or from
[telesia.pages.dev](https://telesia.pages.dev).

## Build from source

Requires Flutter 3.47+ and the Android SDK.

```
flutter create --org com.telesia --project-name agent --platforms android,ios .
python3 tools/patch_android.py
flutter pub get
flutter build apk --release
```

The bundled opencode engine and the signed release are produced by `tools/build_apk.sh` in CI.

## License

MIT — see [LICENSE](LICENSE).
