-- Run after the migrations and Edge Function are deployed and verified.
-- Provision matching secrets separately in Vault and the Edge environment.
create extension if not exists pg_net;
create extension if not exists pg_cron;
select cron.schedule('feedback-push', '* * * * *', $job$
    select net.http_post(
        url := rtrim(url.decrypted_secret, '/') || '/functions/v1/feedback-push',
        headers := jsonb_build_object('Content-Type', 'application/json',
                                      'Authorization', 'Bearer ' || secret.decrypted_secret),
        body := '{}'::jsonb,
        timeout_milliseconds := 55000
    )
    from vault.decrypted_secrets url, vault.decrypted_secrets secret
    where url.name = 'feedback_project_url' and secret.name = 'feedback_push_secret';
$job$);
