## Agent skills

### Issue tracker

Issues live in GitHub Issues (uses `gh` CLI). See `docs/agents/issue-tracker.md`.

### Triage labels

Default five labels: `needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: `GLOSSARY.md` + `docs/adr/` at repo root. See `docs/agents/domain.md`.

### Coding standards

During code review, load `CODING_STANDARDS.md` for architectural and stylistic judgement calls (ADR-0002 state ownership, domain vocabulary, assertion quality, Vault path confinement). Run `node scripts/check-glossary.mjs` for mechanical `GLOSSARY.md` `_Avoid_` vocabulary checks.

### Testing

Two native test seams (`cargo test` on `crates/kenarnevis-core` + `swift test` on `macos/`) and macOS CI checks: see `docs/testing-strategy.md`.

### CoreBridge contracts

Rust-to-Swift UniFFI types and methods live in `crates/kenarnevis-core/src/bridge.rs` and compile via `scripts/build-core.sh`.

### Codebase graph

At session start, check `index_status` for codebase-memory-mcp. When `watch: false` (e.g. `not_session_project`), compare `indexed_at` (or generation/commit) against the latest commit or working-tree changes, and run `index_repository` on the repo root only when the index is stale.

### Parallel sessions

When running concurrent sessions on this repo, work inside an isolated `git worktree` checkout so each session owns its own working tree and SwiftPM build directory.
