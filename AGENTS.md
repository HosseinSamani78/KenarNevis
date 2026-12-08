## Agent skills

### Issue tracker

Issues live in GitHub Issues (uses `gh` CLI). See `docs/agents/issue-tracker.md`.

### Triage labels

Default five labels: `needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: `GLOSSARY.md` + `docs/adr/` at repo root. See `docs/agents/domain.md`.

### Coding standards

Judgement calls (ADR-0002 authoritative Rust core via UniFFI, domain vocabulary, Rust/Swift assertion quality, Vault path confinement): see `CODING_STANDARDS.md`. Mechanical `GLOSSARY.md` `_Avoid_` enforcement runs via `node scripts/check-glossary.mjs`.

### Testing

Two native test seams (`cargo test` on `crates/kenarnevis-core` + `swift test` on `macos/`) and macOS CI checks: see `docs/testing-strategy.md`.

### CoreBridge contracts

Rust-to-Swift UniFFI types and methods live in `crates/kenarnevis-core/src/bridge.rs` and compile via `scripts/build-core.sh`.

### Codebase graph

At session start, check `index_status` for codebase-memory-mcp. If it reports `watch: false` (e.g. `not_session_project`), run `index_repository` on the repo root before you trust graph results. Otherwise the graph can be days old.
