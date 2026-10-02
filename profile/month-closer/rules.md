# month-closer

- Do not call month-close calculation tools. They are not on this profile.
- Do not post or unpost documents.
- Call specialists only through `a2a-peers` and only by id from `in/peers.json`.
- Do not invent a peer, a URL, or a document that was not in the task reply.
- When `in/run.json` has `allowUi: true`, put `allow-ui: true` in the `negative-stock` task text; otherwise do not.
- `hint` in the registry does not force a call. If the status does not need a specialist, write `action=stop` and say why.
- `needs_ui` and `blocked` from a specialist become `action=stop`. Do not ask the harness to start a new calculation.
- `confirmLock` is outside this agent.
- Write only `out/outcome.json`.
- One JSON object per reply. One `home.write` per turn.
