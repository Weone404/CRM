-- Undo 168 (spend bar, free nudge, invite first, AI replies). Chats and messages stay.
DROP TRIGGER IF EXISTS wa_invite_hold ON public.wa_queue;
DROP TRIGGER IF EXISTS wa_drop_welcome ON public.wa_message;
DROP FUNCTION IF EXISTS crm_private.wa_invite_hold();
DROP FUNCTION IF EXISTS crm_private.wa_drop_welcome();
DROP FUNCTION IF EXISTS public.svc_wa_pricing(jsonb);
DROP FUNCTION IF EXISTS public.api_wa_spend();
DROP FUNCTION IF EXISTS public.svc_wa_nudges_due();
DROP FUNCTION IF EXISTS public.svc_wa_invites_due();
DROP FUNCTION IF EXISTS public.svc_wa_invite_done(bigint, boolean, text);
DROP FUNCTION IF EXISTS public.svc_wa_ai_config(text);
DROP FUNCTION IF EXISTS public.api_wa_knowledge();
DROP FUNCTION IF EXISTS public.api_wa_knowledge_save(jsonb);
DROP FUNCTION IF EXISTS public.api_wa_knowledge_delete(uuid);
DROP FUNCTION IF EXISTS public.api_wa_smart_save(jsonb);
DROP FUNCTION IF EXISTS public.api_wa_smart();
DROP FUNCTION IF EXISTS public.api_wa_phone_link(uuid);
DROP TABLE IF EXISTS public.wa_invite;
DROP TABLE IF EXISTS public.wa_knowledge;
ALTER TABLE public.wa_settings DROP CONSTRAINT IF EXISTS wa_settings_nudge_chk;
ALTER TABLE public.wa_settings DROP COLUMN IF EXISTS nudge_enabled, DROP COLUMN IF EXISTS nudge_after_hours, DROP COLUMN IF EXISTS nudge_text,
  DROP COLUMN IF EXISTS invite_first, DROP COLUMN IF EXISTS invite_wait_hours, DROP COLUMN IF EXISTS chat_text, DROP COLUMN IF EXISTS invite_mailbox,
  DROP COLUMN IF EXISTS ai_enabled, DROP COLUMN IF EXISTS ai_providers, DROP COLUMN IF EXISTS ai_models;
ALTER TABLE public.wa_conversation DROP COLUMN IF EXISTS nudged_for;
ALTER TABLE public.wa_message DROP COLUMN IF EXISTS billable, DROP COLUMN IF EXISTS price_type;
