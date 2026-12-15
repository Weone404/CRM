-- Undo 171: back to the 168 knowledge (title + facts). Answers stay; their category, status, counts and example questions go.
DROP FUNCTION IF EXISTS public.api_wa_knowledge_approve(uuid[]);
DROP FUNCTION IF EXISTS public.api_wa_unanswered(text);
DROP FUNCTION IF EXISTS public.api_wa_unanswered_set(bigint, text);
DROP FUNCTION IF EXISTS public.api_wa_saved_replies(text);
DROP FUNCTION IF EXISTS public.api_wa_saved_reply_save(jsonb);
DROP FUNCTION IF EXISTS public.api_wa_saved_reply_delete(uuid);
DROP FUNCTION IF EXISTS public.svc_wa_knowledge_used(uuid[]);
DROP FUNCTION IF EXISTS public.svc_wa_unanswered(text, text, uuid);
DROP FUNCTION IF EXISTS public.svc_wa_template_remove(uuid, boolean);
DROP FUNCTION IF EXISTS public.svc_wa_ai_config(text, boolean);
DROP FUNCTION IF EXISTS public.api_wa_knowledge(text);
DROP TABLE IF EXISTS public.wa_unanswered;
DROP TABLE IF EXISTS public.wa_saved_reply;
DROP FUNCTION IF EXISTS crm_private.wa_qkey(text);
DELETE FROM public.wa_knowledge WHERE status = 'draft';
ALTER TABLE public.wa_knowledge DROP CONSTRAINT IF EXISTS wa_knowledge_status_chk, DROP CONSTRAINT IF EXISTS wa_knowledge_source_chk,
  DROP CONSTRAINT IF EXISTS wa_knowledge_category_chk,
  DROP COLUMN IF EXISTS category, DROP COLUMN IF EXISTS status, DROP COLUMN IF EXISTS source, DROP COLUMN IF EXISTS questions,
  DROP COLUMN IF EXISTS used_count, DROP COLUMN IF EXISTS last_used_at, DROP COLUMN IF EXISTS created_at;

CREATE OR REPLACE FUNCTION public.svc_wa_ai_config(p_brand text DEFAULT 'aviation') RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT jsonb_build_object('enabled', s.ai_enabled, 'providers', to_jsonb(s.ai_providers), 'models', s.ai_models,
    'keys', jsonb_build_object('groq', crm_private.wa_secret('groq_key'), 'gemini', crm_private.wa_secret('gemini_key')),
    'counsellor_phone', s.counsellor_phone,
    'knowledge', coalesce((SELECT jsonb_agg(jsonb_build_object('title', k.title, 'content', k.content) ORDER BY k.title)
                             FROM public.wa_knowledge k WHERE k.active AND k.brand = coalesce(p_brand, 'aviation')), '[]'))
  FROM public.wa_settings s WHERE s.id
$$;

CREATE OR REPLACE FUNCTION public.api_wa_knowledge() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM crm_private.wa_require(false);
  RETURN jsonb_build_object(
    'items', coalesce((SELECT jsonb_agg(to_jsonb(k) ORDER BY k.brand, k.title) FROM public.wa_knowledge k), '[]'),
    'ai_enabled', (SELECT ai_enabled FROM public.wa_settings WHERE id),
    'ai_providers', (SELECT to_jsonb(ai_providers) FROM public.wa_settings WHERE id),
    'keys', jsonb_build_object('groq', crm_private.wa_secret('groq_key') IS NOT NULL, 'gemini', crm_private.wa_secret('gemini_key') IS NOT NULL));
END $$;

CREATE OR REPLACE FUNCTION public.api_wa_knowledge_save(p jsonb) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE kid uuid := nullif(p ->> 'id', '')::uuid; me uuid := crm_private.current_employee_id();
BEGIN
  PERFORM crm_private.wa_require(true);
  IF kid IS NULL THEN
    INSERT INTO public.wa_knowledge (brand, title, content, active, updated_by)
    VALUES (coalesce(nullif(p ->> 'brand', ''), 'aviation'), btrim(p ->> 'title'), btrim(p ->> 'content'), coalesce((p ->> 'active')::boolean, true), me)
    RETURNING id INTO kid;
  ELSE
    UPDATE public.wa_knowledge SET title = btrim(coalesce(p ->> 'title', title)), content = btrim(coalesce(p ->> 'content', content)),
      active = coalesce((p ->> 'active')::boolean, active), updated_at = now(), updated_by = me
     WHERE id = kid;
    IF NOT FOUND THEN RAISE EXCEPTION 'Not found' USING ERRCODE = 'PT404'; END IF;
  END IF;
  RETURN kid;
END $$;

REVOKE ALL ON FUNCTION public.svc_wa_ai_config(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.svc_wa_ai_config(text) TO service_role;
REVOKE ALL ON FUNCTION public.api_wa_knowledge() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.api_wa_knowledge() TO authenticated, service_role;
