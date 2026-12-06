## Agent skills

### Issue tracker

Issues live in GitHub Issues (uses `gh` CLI). See `docs/agents/issue-tracker.md`.

### Triage labels

Default five labels: `needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: `GLOSSARY.md` + `docs/adr/` at repo root. See `docs/agents/domain.md`.

### Coding standards

Judgement calls (ADR-0004 optimistic UI boundaries, context-dependent glossary terms, Rust assertion messages, contract sync): see `CODING_STANDARDS.md`. Mechanical `GLOSSARY.md` `_Avoid_` enforcement runs via `npm run lint:glossary`.