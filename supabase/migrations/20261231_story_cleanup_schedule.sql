-- AppleBook expired Stories cleanup schedule.
-- Prerequisites:
-- 1) Deploy Edge Function: cleanup-expired-stories
-- 2) Set Edge Function secret APPLEBOOK_STORY_CLEANUP_SECRET to a long random value.
-- 3) Store the same value in Supabase Vault as applebook_story_cleanup_secret.
-- 4) Store the project URL in Supabase Vault as applebook_project_url.
-- 5) pg_cron and pg_net must be installed (both were confirmed in this project).
-- This migration never embeds the service_role key in SQL or cron.job.

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    RAISE EXCEPTION 'pg_cron is not installed';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_net') THEN
    RAISE EXCEPTION 'pg_net is not installed';
  END IF;
  IF to_regclass('vault.decrypted_secrets') IS NULL THEN
    RAISE EXCEPTION 'Supabase Vault is unavailable. Enable Vault and store applebook_project_url and applebook_story_cleanup_secret first.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM vault.decrypted_secrets WHERE name = 'applebook_project_url')
     OR NOT EXISTS (SELECT 1 FROM vault.decrypted_secrets WHERE name = 'applebook_story_cleanup_secret') THEN
    RAISE EXCEPTION 'Missing Vault secrets: applebook_project_url and/or applebook_story_cleanup_secret';
  END IF;
END;
$$;

DO $$
DECLARE
  existing_job bigint;
BEGIN
  SELECT jobid INTO existing_job
  FROM cron.job
  WHERE jobname = 'applebook-expired-stories-cleanup'
  LIMIT 1;

  IF existing_job IS NOT NULL THEN
    PERFORM cron.unschedule(existing_job);
  END IF;

  PERFORM cron.schedule(
    'applebook-expired-stories-cleanup',
    '*/15 * * * *',
    $job$
      SELECT net.http_post(
        url := (
          SELECT decrypted_secret
          FROM vault.decrypted_secrets
          WHERE name = 'applebook_project_url'
          LIMIT 1
        ) || '/functions/v1/cleanup-expired-stories',
        headers := jsonb_build_object(
          'Content-Type', 'application/json',
          'x-applebook-cron-secret', (
            SELECT decrypted_secret
            FROM vault.decrypted_secrets
            WHERE name = 'applebook_story_cleanup_secret'
            LIMIT 1
          )
        ),
        body := '{}'::jsonb,
        timeout_milliseconds := 10000
      );
    $job$
  );
END;
$$;

-- Verify with:
-- SELECT jobid, jobname, schedule, active FROM cron.job
-- WHERE jobname = 'applebook-expired-stories-cleanup';
