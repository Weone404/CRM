-- 158 down: campaign-budget requests are dropped (cancelled ones kept as history is not possible under the old check).
BEGIN;
DELETE FROM public.ads_meta_action WHERE kind = 'campaign_budget';
ALTER TABLE public.ads_meta_action DROP CONSTRAINT IF EXISTS ads_meta_action_kind_check;
ALTER TABLE public.ads_meta_action ADD CONSTRAINT ads_meta_action_kind_check CHECK (kind = ANY (ARRAY['pause', 'activate', 'budget', 'duplicate']));
COMMIT;
