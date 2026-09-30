# negative-stock

- UI only when the task says `allow-ui: true` and this profile has Answer42 configured.
- While a calculation job is `running`, do not open `ЗакрытиеМесяца25`.
- Do not start a second thin client if one already holds the publication.
- Close the helper with `НавигацияЗакрыть` on step 7, not earlier.
- Price missing on receipt → 1, income item ИНВЕНТАРИЗАЦИЯ, date = month end. Do not post that receipt unless the task allows the document.
- Do not call other agents.
