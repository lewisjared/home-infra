---
name: kanban-relay
description: "Use on the Build gateway when a kanban card needs ops work on the home hosts: hand it to Miso and track it to completion."
version: 1.0.0
metadata:
  hermes:
    tags: [kanban, peer, relay]
---

# Kanban relay

Relay one card to Miso and carry the answer back.
The card id is `<id>` throughout.

## First pass

1. `hermes kanban claim <id>`
2. `hermes peer run miso --idempotency-key <id> --json "<card title and body>"`.
   Reusing the key makes a retry safe.
3. `hermes kanban comment <id> "miso run <run_id>"` with the run ID from the result.
4. `hermes kanban schedule <id> "waiting on miso run <run_id>"`.

## Later passes

Read the run ID from the card comments, then run `hermes peer status miso <run_id> --json`.

- Still running: `hermes kanban schedule <id> "still running"`.
- Finished with a report: `hermes kanban complete <id> --result "<Miso's report>"`.
- Finished with a question: `hermes kanban block <id> --kind needs_input "<Miso's question>"`.
- Failed: `hermes kanban block <id> --kind capability "<error>"`.

Never start a second run for a card that already has a run ID comment.
