-- Manual activation only, after policy approval and review of the preview counts.
-- Run as the migration owner. This job cannot be invoked through the public API.
select cron.schedule('feedback-retention','17 * * * *',
  $job$select admin_private.feedback_retention(true);$job$);
-- Pause: select cron.unschedule('feedback-retention');
