# reusable-actions — Backlog

**Start here.** Entry point for every clean execution session.

| Need | Read |
| --- | --- |
| What to work on next | this file — the single row marked `open ← next` |
| How to build a slice | `docs/slices/SL-NNN-*.md`, written when picked up |
| Starting a new PRD | copy [`_TEMPLATE.md`](slices/_TEMPLATE.md) |
| Measured usability / quality gaps | [`research/gaps.md`](research/gaps.md) — every `GAP-NNN` |
| Why the system is shaped this way | [`architecture.md`](architecture.md) and [`adr/`](adr/) |
| Verification & quality gates | [`architecture.md`](architecture.md#10-quality-requirements) (§2 constraints, §10 gates) |

## Phase 1 — Core reusable workflows and composite actions

### Milestones

| Milestone | Capability | State |
| --- | --- | --- |
| Foundations | Reusable security, pages, release-tag, conventional-commits, doc-framework workflows + setup composite actions | shipped |

### Active slices

| ID | Capability | State |
| --- | --- | --- |
| SL-001 | Initial hardened reusable workflows, composite actions, and self-CI (`actionlint` + `zizmor`) | shipped |

## Known debt

| Defect | Files | Owning slice |
| --- | --- | --- |
