# 1c-month-close

Закрытие месяца в базе «УТ Закрытие». OneScript держит HTTP MCP расчёта. Диспетчер `kbshff` при необходимости сам вызывает специалистов по A2A.

Период задаётся `--period`. Следующий месяц харнес пускает только если предыдущий в базе закрыт: `monthClosedSuccessfully=true` и `stagesToRecalc=0`.

## Состав

```text
docs/                 зависимости, методика, связи
profile/              диспетчер month-closer и специалисты A2A
profile/registry.yaml подсказки и порты, не автовыбор
tools/a2a-peers/      stdio MCP: list_peers, send_task, get_task
harness/run.os        цикл и сухой прогон
state/checkpoint.md   заметка о прогонах, на запуск не влияет
runs/2022-09.md       журнал уже сделанного прогона
extension/            исходники расширения ЗакрытиеМесяцаMCP без _deploy
```

Секреты — только в `.env` (образец: `.env.example`).

## Сухой прогон

Не ходит в базу, не вызывает модель и не открывает Answer42. Поднимает заглушку карточки `peresort`, проверяет `send_task` и отказ чужому id.

```text
oscript -encoding=utf-8 harness/run.os --dry-run
```

## Боевой вызов

Сначала скрипт спрашивает URL базы, имя и пароль пользователя информационной базы, ключ polza.ai, модель, путь к `kbshff` и при необходимости Answer42. Из имени и пароля он сам собирает заголовок Basic. Секреты пишет в `.env`. В профили `kbshff` попадает адрес `https://api.polza.ai/v1` и имя переменной `POLZA_API_KEY`, не сам ключ.

```text
.\scripts\configure-live.cmd
```

Нужны OneScript, доступ к `http://localhost/UT_Zakr/hs/mcp/` и `MONTH_CLOSE_AUTH`.

Без флагов подтверждения харнес только проверяет публикацию, читает статус и worklist. A2A не поднимается.

```text
oscript -encoding=utf-8 harness/run.os --period 2022-09
```

Расчёт: `--start` вместе с `--confirm-mutations`. Блокировка периода ещё требует `--confirm-lock`. Пустой worklist трёх ручных этапов можно пропустить через `--auto-skip-empty`.

Ход диспетчера и серверы специалистов: `--dispatch`. Нужны `kbshff` и `A2A_TOKEN`. Диспетчер сам выбирает `peresort`, `doc-fix` или `negative-stock`.

Answer42 остаётся в примере профиля `negative-stock` и имеет смысл только с `--allow-ui`.
