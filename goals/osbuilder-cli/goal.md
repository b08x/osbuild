# Goal: OSBuilder CLI Agentic Pipeline Manager

Develop `osbuilder-cli`, a standalone Ruby application and agentic orchestrator that coordinates image building (`osbuild`), package building (`rpmbuild`), and host convergence (`workstation`) as decoupled subsystems. It couples a stateful Thor REPL (`thor-interactive`) and inline Ratatui viewports (`ratatui_ruby`) with dual-mode voice agent input/output, backed by a hybrid contextual retrieval engine (Lance + FTS5 + MCP fused via RRF and local cross-encoder reranking). The execution workflow applies two-phase `ruby_decision_model` gating to a linear pipeline of single-purpose agents driven by `ruby_llm` across cloud providers, local GGUF models, and local CLI runners (`ruby_llm-agy` and `ruby_llm-vibe`).

## Shared Understanding

The accepted facts and constraints defining this project are documented in [facts.md](file:///home/b08x/WorkspaceV3/Syncopated/osbuild/goals/osbuilder-cli/facts.md) (with verification metadata in [facts.meta.json](file:///home/b08x/WorkspaceV3/Syncopated/osbuild/goals/osbuilder-cli/facts.meta.json)).

## Execution Plan

The approved, gated implementation plan is documented in [plan.md](file:///home/b08x/WorkspaceV3/Syncopated/osbuild/goals/osbuilder-cli/plan.md).

## Done Condition

The goal is achieved when:
1. The standalone repository `~/WorkspaceV3/Syncopated/osbuilder-cli` is fully scaffolded, Zeitwerk-compliant, and bundled strictly against [`osbuilder-cli-gemset.json`](file:///home/b08x/WorkspaceV3/Syncopated/osbuild/osbuilder-cli-gemset.json).
2. The Thor REPL (`bin/osbuilder interactive`) and inline Ratatui widgets execute without terminal takeover or scrollback corruption.
3. The hybrid RRF retrieval engine (`lancelot` + FTS5 + `ruby-mcp-client` + `rrf` + `red-candle`) retrieves and reranks relevant context from local codebases and MCP documentation.
4. Two-phase `ruby_decision_model` gating and linear pipeline stages successfully parse, validate, generate, and monitor image/package intents.
5. `ruby_llm` supports cloud providers, local GGUF models, and local CLI runners (`ruby_llm-agy` and `ruby_llm-vibe`).
6. Dual telemetry successfully streams structured events to `systemd-journald` (`journald-logger`) and persists run history in SQLite (ROM/Sequel).
7. The voice agent interface functions with local and cloud engines and cleanly degrades to text/REPL in headless/KVM environments.
8. All test suites pass cleanly: `bundle exec rspec`, `bundle exec cucumber`, and `bundle exec rubocop`.
