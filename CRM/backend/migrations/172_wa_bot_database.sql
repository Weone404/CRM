-- 172: WhatsApp bot, simplified. Each profile has one "Database": everything the bot may tell students, written in
-- plain language in one text box. The AI reads it for every question it answers and replies short, warm and in the
-- student's language. Saving it makes it live at once (no approvals). Answers from 171 are folded into it.
-- AI keys: up to 3 Groq and 2 Gemini keys, tried in order (each Groq key on the main model, then on a lighter Groq
-- model, then Gemini); if all are busy or out of quota a counsellor takes the chat. Keys live in the Vault only.
-- Run after 171. Re-runnable. Undo: 172_wa_bot_database_down.sql.

-- =====================================================================================================================
-- 1. Columns
-- =====================================================================================================================
ALTER TABLE public.wa_profile
  ADD COLUMN IF NOT EXISTS bot_database text NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS bot_database_at timestamptz,
  ADD COLUMN IF NOT EXISTS bot_database_by uuid;
DO $$ BEGIN
  ALTER TABLE public.wa_profile ADD CONSTRAINT wa_profile_bot_database_len CHECK (length(bot_database) <= 20000);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
ALTER TABLE public.wa_settings ADD COLUMN IF NOT EXISTS ai_key_labels jsonb NOT NULL DEFAULT '{}';
UPDATE public.wa_settings SET ai_models = ai_models || '{"groq_fallback": "llama-3.1-8b-instant"}' WHERE id AND NOT ai_models ? 'groq_fallback';

-- 171's answers become the start of each profile's Database (once; only while its Database is still empty).
DO $$
DECLARE p record; txt text;
BEGIN
  FOR p IN SELECT key FROM public.wa_profile WHERE bot_database = '' LOOP
    SELECT string_agg(format('%s%s%s', k.title, E'\n', k.content), E'\n\n' ORDER BY k.category, k.title) INTO txt
      FROM public.wa_knowledge k WHERE k.brand = p.key AND k.active;
    CONTINUE WHEN txt IS NULL;
    UPDATE public.wa_profile SET bot_database = left(txt, 20000), bot_database_at = now() WHERE key = p.key;
    DELETE FROM public.wa_knowledge WHERE brand = p.key;
  END LOOP;
END $$;

-- =====================================================================================================================
-- 2. Key slots and the order they are tried in
-- =====================================================================================================================
CREATE OR REPLACE FUNCTION crm_private.wa_ai_slots() RETURNS TABLE (slot text, provider text, n int)
LANGUAGE sql IMMUTABLE SET search_path = '' AS $$
  VALUES ('groq_key', 'groq', 1), ('groq_key_2', 'groq', 2), ('groq_key_3', 'groq', 3), ('gemini_key', 'gemini', 4), ('gemini_key_2', 'gemini', 5)
$$;

-- Every usable (provider, model, key) in the order to try. Server only: it holds the keys.
CREATE OR REPLACE FUNCTION crm_private.wa_ai_chain() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  WITH s AS (SELECT ai_models FROM public.wa_settings WHERE id),
  k AS (SELECT x.slot, x.provider, x.n, nullif(crm_private.wa_secret(x.slot), '') AS key FROM crm_private.wa_ai_slots() x),
  c AS (
    SELECT 1 AS pass, k.n, k.slot, 'groq' AS provider, coalesce(s.ai_models ->> 'groq', 'openai/gpt-oss-120b') AS model, k.key
      FROM k, s WHERE k.provider = 'groq' AND k.key IS NOT NULL
    UNION ALL
    SELECT 2, k.n, k.slot, 'groq', coalesce(s.ai_models ->> 'groq_fallback', 'llama-3.1-8b-instant'), k.key
      FROM k, s WHERE k.provider = 'groq' AND k.key IS NOT NULL AND coalesce(s.ai_models ->> 'groq_fallback', '') <> ''
    UNION ALL
    SELECT 3, k.n, k.slot, 'gemini', coalesce(s.ai_models ->> 'gemini', 'gemini-flash-latest'), k.key
      FROM k, s WHERE k.provider = 'gemini' AND k.key IS NOT NULL)
  SELECT coalesce(jsonb_agg(jsonb_build_object('slot', c.slot, 'provider', c.provider, 'model', c.model, 'key', c.key) ORDER BY c.pass, c.n), '[]')
    FROM c
$$;

-- What the AI reads: the profile's Database, any answers still kept as separate items, and the key chain.
DROP FUNCTION IF EXISTS public.svc_wa_ai_config(text, boolean);
CREATE OR REPLACE FUNCTION public.svc_wa_ai_config(p_brand text DEFAULT 'aviation', p_drafts boolean DEFAULT false) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT jsonb_build_object('enabled', s.ai_enabled, 'providers', to_jsonb(s.ai_providers), 'models', s.ai_models,
    'keys', jsonb_build_object('groq', crm_private.wa_secret('groq_key'), 'gemini', crm_private.wa_secret('gemini_key')),
    'chain', crm_private.wa_ai_chain(),
    'counsellor_phone', coalesce(nullif((SELECT p.contact_phone FROM public.wa_profile p WHERE p.key = coalesce(p_brand, 'aviation')), ''), s.counsellor_phone),
    'brand_name', (SELECT p.name FROM public.wa_profile p WHERE p.key = coalesce(p_brand, 'aviation')),
    'database', coalesce((SELECT p.bot_database FROM public.wa_profile p WHERE p.key = coalesce(p_brand, 'aviation')), ''),
    'knowledge', coalesce((SELECT jsonb_agg(jsonb_build_object('id', k.id, 'title', k.title, 'content', k.content,
                             'category', k.category, 'questions', to_jsonb(k.questions), 'status', k.status) ORDER BY k.category, k.title)
                             FROM public.wa_knowledge k
                            WHERE k.active AND k.brand = coalesce(p_brand, 'aviation') AND (k.status = 'approved' OR p_drafts)), '[]'))
  FROM public.wa_settings s WHERE s.id
$$;

-- =====================================================================================================================
-- 3. The Bot screen
-- =====================================================================================================================
CREATE OR REPLACE FUNCTION public.api_wa_bot(p_brand text DEFAULT 'aviation') RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE p public.wa_profile; s public.wa_settings;
BEGIN
  PERFORM crm_private.wa_require(false);
  SELECT * INTO p FROM public.wa_profile WHERE key = coalesce(p_brand, 'aviation');
  IF NOT FOUND THEN RAISE EXCEPTION 'Unknown profile' USING ERRCODE = 'PT404'; END IF;
  SELECT * INTO s FROM public.wa_settings WHERE id;
  RETURN jsonb_build_object('database', p.bot_database, 'saved_at', p.bot_database_at,
    'saved_by', (SELECT e.name FROM public.employee e WHERE e.id = p.bot_database_by),
    'ai_enabled', s.ai_enabled,
    'keys', (SELECT jsonb_agg(jsonb_build_object('slot', x.slot, 'provider', x.provider,
               'label', coalesce(s.ai_key_labels ->> x.slot, ''), 'saved', nullif(crm_private.wa_secret(x.slot), '') IS NOT NULL) ORDER BY x.n)
               FROM crm_private.wa_ai_slots() x),
    'unanswered', (SELECT count(*) FROM public.wa_unanswered u WHERE u.state = 'open' AND u.brand = p.key),
    'answers', (SELECT count(*) FROM public.wa_knowledge k WHERE k.brand = p.key));
END $$;

CREATE OR REPLACE FUNCTION public.api_wa_bot_save(p_brand text, p_text text) RETURNS timestamptz
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE t text := btrim(coalesce(p_text, ''));
BEGIN
  PERFORM crm_private.wa_require(true);
  IF length(t) > 20000 THEN RAISE EXCEPTION 'The Database can hold up to 20,000 characters. Shorten it a little.' USING ERRCODE = 'PT422'; END IF;
  UPDATE public.wa_profile SET bot_database = t, bot_database_at = now(), bot_database_by = crm_private.current_employee_id()
   WHERE key = coalesce(p_brand, 'aviation');
  IF NOT FOUND THEN RAISE EXCEPTION 'Unknown profile' USING ERRCODE = 'PT404'; END IF;
  RETURN now();
END $$;

-- Add one question and its answer to the end of the Database (from the unanswered list, the test chat or a chat).
CREATE OR REPLACE FUNCTION public.api_wa_bot_add(p_brand text, p_question text, p_answer text, p_unanswered_id bigint DEFAULT NULL) RETURNS timestamptz
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE q text := btrim(coalesce(p_question, '')); a text := btrim(coalesce(p_answer, '')); cur text;
BEGIN
  PERFORM crm_private.wa_require(true);
  IF length(a) < 2 THEN RAISE EXCEPTION 'Write the answer first' USING ERRCODE = 'PT422'; END IF;
  SELECT bot_database INTO cur FROM public.wa_profile WHERE key = coalesce(p_brand, 'aviation') FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Unknown profile' USING ERRCODE = 'PT404'; END IF;
  cur := btrim(cur || E'\n\n' || CASE WHEN q <> '' THEN q || E'\n' ELSE '' END || a);
  IF length(cur) > 20000 THEN RAISE EXCEPTION 'The Database is full (20,000 characters). Shorten older text first.' USING ERRCODE = 'PT422'; END IF;
  UPDATE public.wa_profile SET bot_database = cur, bot_database_at = now(), bot_database_by = crm_private.current_employee_id()
   WHERE key = coalesce(p_brand, 'aviation');
  UPDATE public.wa_unanswered SET state = 'answered' WHERE brand = coalesce(p_brand, 'aviation')
     AND (id = p_unanswered_id OR (q <> '' AND qkey = crm_private.wa_qkey(q) AND state = 'open'));
  RETURN now();
END $$;

-- Keys: paste to add or replace (straight into the Vault); remove. Only "saved" is ever shown.
CREATE OR REPLACE FUNCTION public.api_wa_ai_key_save(p_slot text, p_value text, p_label text DEFAULT NULL) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE v text := btrim(coalesce(p_value, '')); sid uuid; prov text;
BEGIN
  PERFORM crm_private.wa_require(true);
  SELECT provider INTO prov FROM crm_private.wa_ai_slots() WHERE slot = p_slot;
  IF prov IS NULL THEN RAISE EXCEPTION 'Unknown key slot' USING ERRCODE = 'PT422'; END IF;
  IF v <> '' THEN
    IF length(v) NOT BETWEEN 8 AND 400 OR v ~ '\s' THEN RAISE EXCEPTION 'That key does not look right: paste the whole value, no spaces' USING ERRCODE = 'PT422'; END IF;
    IF prov = 'groq' AND v !~ '^gsk_' THEN RAISE EXCEPTION 'A Groq key starts with gsk_' USING ERRCODE = 'PT422'; END IF;
    SELECT id INTO sid FROM vault.secrets WHERE name = 'wa_' || p_slot;
    IF sid IS NULL THEN PERFORM vault.create_secret(v, 'wa_' || p_slot, 'WhatsApp AI ' || p_slot); ELSE PERFORM vault.update_secret(sid, v); END IF;
  END IF;
  IF p_label IS NOT NULL THEN
    UPDATE public.wa_settings SET ai_key_labels = ai_key_labels || jsonb_build_object(p_slot, left(btrim(p_label), 40)), updated_at = now() WHERE id;
  END IF;
  PERFORM crm_private.wa_log(NULL, 'ai_key_saved', jsonb_build_object('slot', p_slot), false, coalesce(crm_private.current_employee_id()::text, 'staff'));
END $$;

CREATE OR REPLACE FUNCTION public.api_wa_ai_key_remove(p_slot text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM crm_private.wa_require(true);
  IF NOT EXISTS (SELECT 1 FROM crm_private.wa_ai_slots() WHERE slot = p_slot) THEN RAISE EXCEPTION 'Unknown key slot' USING ERRCODE = 'PT422'; END IF;
  DELETE FROM vault.secrets WHERE name = 'wa_' || p_slot;
  UPDATE public.wa_settings SET ai_key_labels = ai_key_labels - p_slot, updated_at = now() WHERE id;
  PERFORM crm_private.wa_log(NULL, 'ai_key_removed', jsonb_build_object('slot', p_slot), false, coalesce(crm_private.current_employee_id()::text, 'staff'));
END $$;

-- =====================================================================================================================
-- 4. Rights
-- =====================================================================================================================
REVOKE ALL ON FUNCTION crm_private.wa_ai_slots(), crm_private.wa_ai_chain() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.svc_wa_ai_config(text, boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.svc_wa_ai_config(text, boolean) TO service_role;
DO $$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY['api_wa_bot(text)', 'api_wa_bot_save(text, text)', 'api_wa_bot_add(text, text, text, bigint)',
    'api_wa_ai_key_save(text, text, text)', 'api_wa_ai_key_remove(text)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO authenticated, service_role', f);
  END LOOP;
END $$;
