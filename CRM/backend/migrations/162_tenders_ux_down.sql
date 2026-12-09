-- 162 down: removes the 162 additions. Run 161_tenders.sql again afterwards to put its list/meta/tender functions back.
DROP TRIGGER IF EXISTS td_history_changed ON public.td_tender_history;
DROP FUNCTION IF EXISTS public.api_td_mute_save(text[]);
DROP FUNCTION IF EXISTS crm_private.td_history_changed(), crm_private.td_docs(jsonb), crm_private.td_url_decode(text),
  crm_private.td_mute_words(), crm_private.td_is_muted(text, text[]), crm_private.td_is_auction(public.td_tender);
DROP TABLE IF EXISTS public.td_seen;
ALTER TABLE public.td_tender DROP COLUMN IF EXISTS changed_at;
DELETE FROM public.td_settings WHERE key = 'mute_words';
