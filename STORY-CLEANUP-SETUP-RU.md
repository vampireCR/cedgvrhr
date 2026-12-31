# Автоматическая очистка Stories AppleBook

Функция удаляет истёкшие истории пакетами до 200 записей. Сначала удаляет медиа через Supabase Storage API, затем удаляет строки `ab_stories` (связанные просмотры удаляются каскадно). При ошибке Storage строки историй сохраняются для повторной попытки.

## 1. Развернуть Edge Function

Из корня репозитория:

```bash
supabase functions deploy cleanup-expired-stories --no-verify-jwt
```

Функция сама проверяет заголовок `x-applebook-cron-secret`. Установить секрет:

```bash
supabase secrets set APPLEBOOK_STORY_CLEANUP_SECRET="<длинный случайный секрет>"
```

Используйте один и тот же случайный секрет далее в Vault. Не используйте service_role key как этот секрет.

## 2. Сохранить параметры в Supabase Vault

В Dashboard: Project Settings / Vault (или Database / Vault — расположение зависит от версии Dashboard). Создать два секрета:

- `applebook_project_url` — полный URL проекта, например `https://YOUR_PROJECT_REF.supabase.co`
- `applebook_story_cleanup_secret` — то же значение, что `APPLEBOOK_STORY_CLEANUP_SECRET` из шага 1.

Не сохраняйте service_role key в SQL-файле, GitHub или cron-команде.

## 3. Запустить миграцию расписания

В SQL Editor выполнить `supabase/migrations/20261231_story_cleanup_schedule.sql`.

Она создаёт/пересоздаёт одно задание `applebook-expired-stories-cleanup`, запускаемое каждые 15 минут.

## 4. Проверить

```sql
SELECT jobid, jobname, schedule, active
FROM cron.job
WHERE jobname = 'applebook-expired-stories-cleanup';
```

История выполнения:

```sql
SELECT jobid, status, return_message, start_time, end_time
FROM cron.job_run_details
WHERE jobid = (
  SELECT jobid FROM cron.job
  WHERE jobname = 'applebook-expired-stories-cleanup'
  LIMIT 1
)
ORDER BY start_time DESC
LIMIT 10;
```

HTTP-вызовы pg_net (если нужна диагностика):

```sql
SELECT id, status_code, content, timed_out, error_msg, created
FROM net._http_response
ORDER BY created DESC
LIMIT 10;
```

Примечание: `pg_cron` и `pg_net` обычно работают асинхронно. Успешное выполнение cron SQL подтверждает только постановку HTTP-запроса, а не успешную очистку. Проверяйте ответ Edge Function / логи функции.
