# Facts

- osbuilder-cli is scaffolded as a standalone Ruby gem/application in ~/WorkspaceV3/Syncopated/osbuilder-cli with a Zeitwerk-compliant namespace (OSBuilder).
- Project dependencies strictly adhere to osbuilder-cli-gemset.json, bundling ratatui_ruby, thor-interactive, ruby_llm, ruby_decision_model, rrf, lancelot, parsekit, journald-logger, dry-struct, rom, rom-sql, and sqlite3.
- An interactive Thor REPL (bin/osbuilder interactive) driven by thor-interactive preserves session state across commands with auto-completion for subcommands, targets, and intent parameters.
- ratatui_ruby inline viewports render rich, transient terminal UI components (component multi-selectors, intent diff views, live build progress gauges) without taking over full-screen scrollback.
- A dual-mode voice agent interface supports voice-to-text input via local engines (transcribe.cpp / whisper.cpp Ruby bindings) and cloud providers (Groq Whisper, Mistral Voxtral) with local (supertonic-3) or cloud TTS synthesis.
- Contextual queries parallelize local Lance vector search (lancelot), exact/phrase lexical lookup (phrasekit / SQLite FTS5), and external MCP tool responses into unified candidate pools.
- Candidate retrieval results are fused using Reciprocal Rank Fusion (rrf) and re-ranked with a local red-candle cross-encoder model to assemble prioritized LLM context windows.
- ruby_decision_model executes two-phase gating: pre-dispatch routing (confidence scoring, intent classification, model selection) and post-generation validation (scoring generated blueprints and kickstarts against security and disk constraints).
- Agentic reasoning follows a rigid, linear pipeline of single-purpose agents (IntentParser -> Validator -> Generator -> Monitor) passing immutable dry-struct typed payloads without dynamic peer delegation.
- Language model generation defaults to cloud providers (OpenRouter, Codex, Gemini, Anthropic) via ruby_llm, while preserving an offline fallback path via ruby_llm-red_candle / local GGUF models.
- A declarative config file (~/.config/osbuilder/mcp.json or .mcp.json) loaded via ruby-mcp-client connects to Context7, DeepWiki, Ansible, and Codebase Memory servers over stdio and SSE.
- A dual-sink logging architecture sends structured events to systemd-journald via journald-logger (identifiable by SYSLOG_IDENTIFIER=osbuilder-cli) while storing pipeline run history and decision traces in SQLite via ROM/Sequel.
- osbuilder-cli orchestrates osbuild, rpmbuild, and workstation as decoupled external subsystems using tty-command for local executions and net-ssh for remote builders without merging sibling codebases.
- An automated diagnostic command ingests build logs or journald traces, runs hybrid RRF retrieval against codebase docs, and outputs structured root-cause explanations and corrective recipes.
- Roda web and webhook services are deferred to Phase 2 daemon expansion, reserving architectural extension points for OpenGAP git-agent interoperability with Mistral Vibe.
