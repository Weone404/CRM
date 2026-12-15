-- Undo 172: back to 171 (answers as separate items). The Database text and the extra key slots go; answers folded
-- into a Database in 172 are not recreated as separate items (copy the text first if you need it).
DROP FUNCTION IF EXISTS public.api_wa_bot(text);
DROP FUNCTION IF EXISTS public.api_wa_bot_save(text, text);
DROP FUNCTION IF EXISTS public.api_wa_bot_add(text, text, text, bigint);
DROP FUNCTION IF EXISTS public.api_wa_ai_key_save(text, text, text);
DROP FUNCTION IF EXISTS public.api_wa_ai_key_remove(text);
DROP FUNCTION IF EXISTS public.svc_wa_ai_config(text, boolean);
DROP FUNCTION IF EXISTS crm_private.wa_ai_chain();
DROP FUNCTION IF EXISTS crm_private.wa_ai_slots();
DELETE FROM vault.secrets WHERE name IN ('wa_groq_key_2', 'wa_groq_key_3', 'wa_gemini_key_2');
ALTER TABLE public.wa_profile DROP CONSTRAINT IF EXISTS wa_profile_bot_database_len,
  DROP COLUMN IF EXISTS bot_database, DROP COLUMN IF EXISTS bot_database_at, DROP COLUMN IF EXISTS bot_database_by;
ALTER TABLE public.wa_settings DROP COLUMN IF EXISTS ai_key_labels;
UPDATE public.wa_settings SET ai_models = ai_models - 'groq_fallback' WHERE id;

CREATE OR REPLACE FUNCTION public.svc_wa_ai_config(p_brand text DEFAULT 'aviation', p_drafts boolean DEFAULT false) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT jsonb_build_object('enabled', s.ai_enabled, 'providers', to_jsonb(s.ai_providers), 'models', s.ai_models,
    'keys', jsonb_build_object('groq', crm_private.wa_secret('groq_key'), 'gemini', crm_private.wa_secret('gemini_key')),
    'counsellor_phone', s.counsellor_phone,
    'brand_name', (SELECT p.name FROM public.wa_profile p WHERE p.key = coalesce(p_brand, 'aviation')),
    'knowledge', coalesce((SELECT jsonb_agg(jsonb_build_object('id', k.id, 'title', k.title, 'content', k.content,
                             'category', k.category, 'questions', to_jsonb(k.questions), 'status', k.status) ORDER BY k.category, k.title)
                             FROM public.wa_knowledge k
                            WHERE k.active AND k.brand = coalesce(p_brand, 'aviation') AND (k.status = 'approved' OR p_drafts)), '[]'))
  FROM public.wa_settings s WHERE s.id
$$;

REVOKE ALL ON FUNCTION public.svc_wa_ai_config(text, boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.svc_wa_ai_config(text, boolean) TO service_role;
