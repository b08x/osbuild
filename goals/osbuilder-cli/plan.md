# Implementation Plan: OSBuilder CLI Agentic Pipeline Manager

## Solution Approach

`osbuilder-cli` is a standalone Ruby CLI application and agentic orchestrator residing in `~/WorkspaceV3/Syncopated/osbuilder-cli`. It coordinates the three core Syncopated workstation infrastructure repositories (`osbuild`, `rpmbuild`, and `workstation`) as decoupled subsystems.

The architecture strictly adheres to [`osbuilder-cli-gemset.json`](file:///home/b08x/WorkspaceV3/Syncopated/osbuild/osbuilder-cli-gemset.json) and couples:
1. **Interactive State & Rich UI**: A `thor-interactive` REPL console paired with `ratatui_ruby` inline viewports to gather deterministic parameters and stream live progress without hijacking terminal scrollback.
2. **Dual-Mode Voice Agent**: Local (`whisper.cpp`/`transcribe.cpp` + `supertonic-3` TTS) and cloud (Groq Whisper, Mistral Voxtral) voice input/output, with seamless graceful degradation in headless, containerized, and KVM image environments.
3. **Hybrid Context Retrieval**: Parallel retrieval across Lance vector search (`lancelot`), lexical exact/phrase indexing (`phrasekit`/SQLite FTS5), and MCP servers (`ruby-mcp-client`), fused via Reciprocal Rank Fusion (`rrf`) and reranked with local cross-encoders (`red-candle`).
4. **Deterministic Decision & Agent Stages**: A two-phase `ruby_decision_model` gating layer (pre-dispatch routing + post-generation validation) controlling a linear agent pipeline (`IntentParser` -> `Validator` -> `Generator` -> `Monitor`).
5. **Pluggable CLI Runners & LLM Providers**: Driven by `ruby_llm`, supporting cloud APIs (OpenRouter, Codex, Gemini, Anthropic), local quantized GGUF models (`ruby_llm-red_candle`), and local CLI agent runners via `ruby_llm-agy` (invoking local Antigravity `agy -p`) and `ruby_llm-vibe` (invoking Mistral Vibe `vibe -p` and OpenGAP git-agent profiles).
6. **Robust System Telemetry**: Dual logging sinks to native `systemd-journald` (`journald-logger`) and persistent SQLite storage (via ROM/Sequel).

---

## Ordered Implementation Steps

### Step 1: Standalone Project Scaffolding & Gemset Reconciliation
Establish the standalone repository with Zeitwerk autoloading, bundle dependencies adhering to `osbuilder-cli-gemset.json` (including path/gem references for `ruby_llm-agy` and `ruby_llm-vibe`), and set up baseline tasks.
- **Systems/Files**:
  - `~/WorkspaceV3/Syncopated/osbuilder-cli/Gemfile`
  - `~/WorkspaceV3/Syncopated/osbuilder-cli/osbuilder-cli.gemspec`
  - `~/WorkspaceV3/Syncopated/osbuilder-cli/.ruby-version` (4.0.4)
  - `~/WorkspaceV3/Syncopated/osbuilder-cli/Rakefile`
  - `~/WorkspaceV3/Syncopated/osbuilder-cli/Justfile`
  - `~/WorkspaceV3/Syncopated/osbuilder-cli/lib/osbuilder.rb`
  - `~/WorkspaceV3/Syncopated/osbuilder-cli/lib/osbuilder/version.rb`
  - `~/WorkspaceV3/Syncopated/osbuilder-cli/lib/osbuilder/config.rb` (loaded via `dotenv` & `tty-config`)
- **Verification**:
  - `cd ~/WorkspaceV3/Syncopated/osbuilder-cli && bundle check || bundle install`
  - `bundle exec ruby -e "require 'osbuilder'; puts OSBuilder::VERSION"`

---

### Step 2: Domain Contracts & Persistence Layer (`dry-struct` + `ROM`/`Sequel` + `sqlite3`)
Define typed, immutable domain models for intents, builds, decisions, and runs. Set up SQLite schema migrations and repositories.
- **Systems/Files**:
  - `lib/osbuilder/domain/types.rb`
  - `lib/osbuilder/domain/intent.rb`
  - `lib/osbuilder/domain/build_run.rb`
  - `lib/osbuilder/domain/decision_record.rb`
  - `lib/osbuilder/persistence/database.rb`
  - `lib/osbuilder/persistence/relations/runs.rb`
  - `lib/osbuilder/persistence/relations/decisions.rb`
  - `lib/osbuilder/persistence/repositories/runs_repo.rb`
- **Verification**:
  - `bundle exec rspec spec/domain/ spec/persistence/`

---

### Step 3: Structured Logging & Telemetry (`journald-logger` + Dual-Sink Dispatch)
Implement the dual-sink logging architecture sending structured events to `systemd-journald` while persisting run history and decision traces in SQLite.
- **Systems/Files**:
  - `lib/osbuilder/telemetry/logger.rb`
  - `lib/osbuilder/telemetry/journald_sink.rb` (`SYSLOG_IDENTIFIER=osbuilder-cli`)
  - `lib/osbuilder/telemetry/sqlite_sink.rb`
- **Verification**:
  - `bundle exec rspec spec/telemetry/`
  - Test run logging and inspect via: `journalctl -t osbuilder-cli -n 5`

---

### Step 4: Subsystem Drivers for `osbuild`, `rpmbuild`, and `workstation`
Implement decoupled adapters using `tty-command` for local process invocation and `net-ssh` for remote builder execution on `tinybot`.
- **Systems/Files**:
  - `lib/osbuilder/drivers/base_driver.rb`
  - `lib/osbuilder/drivers/osbuild_driver.rb` (invokes `just iso <name>`, `just bootc`, inspects blueprints)
  - `lib/osbuilder/drivers/rpmbuild_driver.rb` (invokes `rpmbuild.yml` or `fpm`)
  - `lib/osbuilder/drivers/workstation_driver.rb` (inspects workstation playbooks, roles, and firstboot configs)
  - `lib/osbuilder/drivers/remote_executor.rb` (`net-ssh`)
- **Verification**:
  - `bundle exec rspec spec/drivers/`

---

### Step 5: Declarative MCP Client Management (`ruby-mcp-client`)
Build the MCP client integration layer supporting stdio and SSE connections with pre-configured server definitions.
- **Systems/Files**:
  - `lib/osbuilder/mcp/client_manager.rb`
  - `lib/osbuilder/mcp/presets.rb` (Context7, DeepWiki, Ansible, Codebase Memory)
  - `config/mcp.json.example`
- **Verification**:
  - `bundle exec rspec spec/mcp/`

---

### Step 6: Contextual Retrieval Engine (Lance + FTS5 + RRF + Cross-Encoder Reranker)
Create the hybrid retrieval pipeline that queries local vectors (`lancelot`), lexical/phrase indexes (`phrasekit`/SQLite FTS5), and MCP documentation, merging via Reciprocal Rank Fusion (`rrf`) and reranking via `red-candle`.
- **Systems/Files**:
  - `lib/osbuilder/retrieval/vector_store.rb` (`lancelot`)
  - `lib/osbuilder/retrieval/lexical_store.rb` (`phrasekit` + SQLite FTS5)
  - `lib/osbuilder/retrieval/mcp_retriever.rb`
  - `lib/osbuilder/retrieval/fusion.rb` (`rrf`)
  - `lib/osbuilder/retrieval/reranker.rb` (`red-candle`)
- **Verification**:
  - `bundle exec rspec spec/retrieval/`

---

### Step 7: Two-Phase Decision Gating & Linear Agent Pipeline with CLI Runners (`ruby_llm-agy` & `ruby_llm-vibe`)
Implement `ruby_decision_model` gating and linear agent pipeline stages passing typed `dry-struct` state. Configure `ruby_llm` runners to support cloud providers, local GGUF models, and local agent runners (`agy` and `vibe`).
- **Systems/Files**:
  - `lib/osbuilder/agents/decision_gate.rb` (`ruby_decision_model` pre-dispatch & post-validation)
  - `lib/osbuilder/agents/runners/provider_registry.rb` (registers OpenRouter, Anthropic, `ruby_llm-agy`, `ruby_llm-vibe`)
  - `lib/osbuilder/agents/stages/intent_parser.rb`
  - `lib/osbuilder/agents/stages/validator.rb` (checks disk sizing, schema, hardening constraints)
  - `lib/osbuilder/agents/stages/generator.rb` (`ruby_llm` blueprint & kickstart synthesis)
  - `lib/osbuilder/agents/stages/monitor.rb` (asynchronous build monitoring)
  - `lib/osbuilder/agents/pipeline.rb`
- **Verification**:
  - `bundle exec rspec spec/agents/`
  - `bundle exec cucumber features/agent_pipeline.feature`

---

### Step 8: Interactive CLI, Thor REPL, and Ratatui Inline Viewports
Develop the user-facing CLI and interactive console combining `thor-interactive` with `ratatui_ruby` inline viewports.
- **Systems/Files**:
  - `bin/osbuilder`
  - `lib/osbuilder/cli/main.rb`
  - `lib/osbuilder/cli/interactive.rb` (`thor-interactive` REPL loop)
  - `lib/osbuilder/tui/inline_viewports.rb`
  - `lib/osbuilder/tui/widgets/component_picker.rb`
  - `lib/osbuilder/tui/widgets/diff_viewer.rb`
  - `lib/osbuilder/tui/widgets/build_progress.rb`
- **Verification**:
  - `bundle exec bin/osbuilder --help`
  - Headless Ratatui test suite: `bundle exec rspec spec/tui/`

---

### Step 9: Dual-Engine Voice Agent Layer with Headless / KVM Image Graceful Degradation
Integrate voice input transcription (local `whisper.cpp`/`transcribe.cpp` and cloud Groq/Mistral Voxtral) with local/cloud speech synthesis. Provide deterministic detection and fallback for KVM VM instances and headless environments.
- **Systems/Files**:
  - `lib/osbuilder/voice/transcription.rb`
  - `lib/osbuilder/voice/synthesizer.rb` (`supertonic-3` / cloud)
  - `lib/osbuilder/voice/agent.rb`
  - `lib/osbuilder/voice/device_probe.rb` (detects audio I/O, safely bypassing voice loops in headless/KVM environments)
- **Verification**:
  - `bundle exec rspec spec/voice/` (mocked audio test harness & headless probe specs)

---

### Step 10: Diagnostic & Troubleshooting Command (`osbuilder diagnose`)
Implement log ingestion and automated root-cause analysis for build failures and journald error traces.
- **Systems/Files**:
  - `lib/osbuilder/diagnostics/log_parser.rb` (`parsekit` / `yajl-ruby`)
  - `lib/osbuilder/diagnostics/troubleshooter.rb` (queries hybrid retrieval for errors and generates fixes)
  - `lib/osbuilder/cli/diagnose_command.rb`
- **Verification**:
  - `bundle exec rspec spec/diagnostics/`
  - `bundle exec bin/osbuilder diagnose --sample spec/fixtures/sample_build_failure.log`

---

### Step 11: End-to-End BDD Scenarios, RuboCop, and SIFT Audit
Complete the full test suite with Cucumber acceptance features, style linting, and quality review.
- **Systems/Files**:
  - `features/intent_build.feature`
  - `features/diagnostics.feature`
  - `.rubocop.yml`
  - `README.md`
- **Verification**:
  - `bundle exec cucumber`
  - `bundle exec rubocop`
  - `bundle exec rspec`

---

## Risks and Mitigations

| Risk | Impact | Mitigation Strategy |
|---|---|---|
| Native Rust extension compilation (`red-candle`, `ratatui_ruby`, `rubydex`, `phrasekit`, `tokenkit` via `rb_sys`) | Build failure on minimal build environments | Pin toolchain versions in `.ruby-version` (4.0.4) and verify system `cargo`/`rustc` presence during pre-flight checks. |
| Audio hardware unavailable in headless, containerized, or KVM image environments | Voice agent initialization failure | `DeviceProbe` automatically detects headless/KVM environments and cleanly bypasses audio capture, defaulting to the interactive Thor/Ratatui REPL. |
| External MCP servers unreachable or rate-limited | Retrieval slowdown or query failure | Implement short circuit timeouts and fall back cleanly to local SQLite FTS5 and Lance vector indices. |
| Subsystem command drift (`osbuild` / `workstation` Justfile/recipe changes) | Driver execution mismatch | Use schema-validated driver adapters with explicit error boundary checks and dry-run verification. |
| Runner CLI version mismatch (`agy` or `vibe` CLI updates) | Subprocess JSON output protocol errors | Encapsulate CLI invocations through verified adapter gems (`ruby_llm-agy` and `ruby_llm-vibe`) with unit test mocks for CLI stream formats. |
