# Связи

```text
harness/run.os
  ├─ JSON-RPC  month_close_*     →  UT_Zakr /hs/mcp/
  ├─ kbshff a2a                  →  peresort, doc-fix, negative-stock
  └─ kbshff run month-closer
        └─ stdio MCP a2a-peers   →  POST /jsonrpc  SendMessage | GetTask
```

Харнес держит длинные вызовы закрытия месяца. Клиент HTTP у `kbshff` говорит на Streamable HTTP и по умолчанию ждёт ответ около 20 секунд, а сервер расширения отвечает обычным JSON-RPC и считает минутами. Поэтому `month_close_*` в профиль диспетчера не подключаются.

Специалисты — отдельные профили. Каждый боевой ход диспетчера предваряется `kbshff a2a` на loopback с `--token-env A2A_TOKEN`. Карточка: `GET /.well-known/agent-card.json`. Задачи: `POST /jsonrpc`, методы `SendMessage` и `GetTask`. Одна задача — один ход без истории, только текст.

Исходящего A2A-клиента в `kbshff` нет. Диспетчер вызывает специалистов через `tools/a2a-peers`: `list_peers`, `send_task`, `get_task`. Мост берёт адреса из файла сверстников и отклоняет неизвестный id. Харнес `SendMessage` не шлёт: в `--dry-run` тот же обработчик моста вызывается самопроверкой, без модели.

## Файл сверстников

Харнес пишет `runs/<period>/dispatcher/in/peers.json` и копию `runs/current-peers.json`. Поля элемента: `id`, `agent`, `url`, `port`, `hint`. `hint` — подсказка диспетчеру, не команда харнеса выбрать специалиста.

Домашний каталог движка `kbshff` может лежать только под `.kuibysheff/`. Харнес передаёт `--home homes/<period>/dispatcher` и `--home homes/<period>/<agent>`, копирует вход диспетчера в `homes/.../dispatcher/in`, а специалистам кладёт в `in/` как минимум `playbook.md` и `run.json`, затем забирает `out/outcome.json` обратно в `runs/<period>/dispatcher/out/`.

## Текст задачи и ответ специалиста

Диспетчер собирает текст сам: период, код этапа, выдержка статуса, что сделать. При `allowUi=true` в `run.json` в текст задачи для `negative-stock` обязательно входит `allow-ui: true` — иначе специалист не трогает Answer42. Ответ специалиста — текст:

```text
status: found|not_found|fixed|blocked|needs_ui
summary: ...
documents: ...
proposedActions: ...
```

Файловые части A2A сервер не принимает.

## Итог диспетчера

`out/outcome.json`:

```json
{
  "action": "skip",
  "reason": "почему",
  "proposals": [
    {
      "peer": "peresort",
      "status": "found",
      "summary": "...",
      "documents": [],
      "proposedActions": []
    }
  ]
}
```

`action`: `skip`, `resume` или `stop`.

Харнес применяет к базе только свои вызовы MCP:

- `month_close_start` — если переданы и `--start`, и `--confirm-mutations`. `confirmLock` уходит в аргументы только вместе с `--confirm-lock`.
- `month_close_resume` с `skip=true` — для трёх этапов с пустым worklist, если переданы `--auto-skip-empty` и есть `jobId`.
- `month_close_resume` с решением из итога — только при `action=resume` и `--confirm-mutations`.

Предложения поправить документы (`proposedActions`) харнес в базу не отправляет: отдельного инструмента записи документов нет. Без `--confirm-mutations` они остаются в журнале, цикл останавливается. После `blocked` или `needs_ui` новый расчёт не стартует.

`--allow-ui` разрешает профилю `negative-stock` описанный в его конфиге Answer42. Харнес второй тонкий клиент сам не открывает.
