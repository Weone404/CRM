-- 171: WhatsApp bot brain. One place to see and teach what the bot may answer.
--   Knowledge: question -> answer pairs with a category, example questions, and a status. Only APPROVED answers reach
--     the AI; drafts (from the website or a teammate) wait for a tap on Approve. Each answer counts how often it was used.
--   Unanswered: every question the bot could not answer from approved knowledge, grouped (same words = one row) with
--     how many times it was asked. Answering one turns it into knowledge.
--   Saved replies: short texts the team taps in the Inbox (free inside the 24-hour window).
--   Templates: an unused template can be removed from Meta and the CRM (wa-admin "template_remove" checks it first).
-- Run after 150, 166-170. Re-runnable. Undo: 171_wa_bot_brain_down.sql.

-- =====================================================================================================================
-- 1. Knowledge v2
-- =====================================================================================================================
ALTER TABLE public.wa_knowledge
  ADD COLUMN IF NOT EXISTS category text NOT NULL DEFAULT 'General',
  ADD COLUMN IF NOT EXISTS status text NOT NULL DEFAULT 'approved',
  ADD COLUMN IF NOT EXISTS source text NOT NULL DEFAULT 'team',
  ADD COLUMN IF NOT EXISTS questions text[] NOT NULL DEFAULT '{}',
  ADD COLUMN IF NOT EXISTS used_count int NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS last_used_at timestamptz,
  ADD COLUMN IF NOT EXISTS created_at timestamptz NOT NULL DEFAULT now();
DO $$ BEGIN
  ALTER TABLE public.wa_knowledge ADD CONSTRAINT wa_knowledge_status_chk CHECK (status IN ('approved', 'draft'));
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  ALTER TABLE public.wa_knowledge ADD CONSTRAINT wa_knowledge_source_chk CHECK (source IN ('team', 'website', 'inbox', 'test'));
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  ALTER TABLE public.wa_knowledge ADD CONSTRAINT wa_knowledge_category_chk CHECK (length(category) BETWEEN 1 AND 40);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

-- =====================================================================================================================
-- 2. Unanswered questions and saved replies
-- =====================================================================================================================
CREATE TABLE IF NOT EXISTS public.wa_unanswered (
  id bigserial PRIMARY KEY,
  brand text NOT NULL DEFAULT 'aviation' REFERENCES public.wa_profile(key) ON UPDATE CASCADE ON DELETE CASCADE,
  qkey text NOT NULL,                                    -- the question in plain lower-case words: one row per wording
  question text NOT NULL,                                -- the latest way it was asked
  asked int NOT NULL DEFAULT 1,
  conversation_id uuid REFERENCES public.wa_conversation(id) ON DELETE SET NULL,
  state text NOT NULL DEFAULT 'open' CHECK (state IN ('open', 'answered', 'ignored')),
  knowledge_id uuid REFERENCES public.wa_knowledge(id) ON DELETE SET NULL,
  first_at timestamptz NOT NULL DEFAULT now(), last_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (brand, qkey));
CREATE INDEX IF NOT EXISTS wa_unanswered_open_idx ON public.wa_unanswered (brand, asked DESC) WHERE state = 'open';

CREATE TABLE IF NOT EXISTS public.wa_saved_reply (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  brand text NOT NULL DEFAULT 'aviation' REFERENCES public.wa_profile(key) ON UPDATE CASCADE ON DELETE CASCADE,
  title text NOT NULL CHECK (length(title) BETWEEN 1 AND 60),
  body text NOT NULL CHECK (length(body) BETWEEN 1 AND 4000),
  sort int NOT NULL DEFAULT 0,
  updated_at timestamptz NOT NULL DEFAULT now(), updated_by uuid);

DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['wa_unanswered', 'wa_saved_reply'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM anon, authenticated', t);
    EXECUTE format('GRANT ALL ON public.%I TO service_role', t);
  END LOOP;
END $$;
GRANT USAGE, SELECT ON SEQUENCE public.wa_unanswered_id_seq TO service_role;

-- The same question in different case, spacing or punctuation counts as one.
CREATE OR REPLACE FUNCTION crm_private.wa_qkey(p text) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = '' AS $$
  SELECT left(btrim(regexp_replace(regexp_replace(lower(coalesce(p, '')), '[^[:alnum:][:space:]]+', ' ', 'g'), '\s+', ' ', 'g')), 200)
$$;

-- =====================================================================================================================
-- 3. What the AI reads (approved only; the test chat may include drafts)
-- =====================================================================================================================
DROP FUNCTION IF EXISTS public.svc_wa_ai_config(text);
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

-- The AI used these answers (counts shown next to each answer).
CREATE OR REPLACE FUNCTION public.svc_wa_knowledge_used(p_ids uuid[]) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
  UPDATE public.wa_knowledge SET used_count = used_count + 1, last_used_at = now() WHERE id = ANY (coalesce(p_ids, '{}'))
$$;

-- A question the bot could not answer. Very short texts ("ok", "hi") are not questions.
CREATE OR REPLACE FUNCTION public.svc_wa_unanswered(p_brand text, p_text text, p_conv uuid DEFAULT NULL) RETURNS bigint
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE k text := crm_private.wa_qkey(p_text); rid bigint;
BEGIN
  IF length(k) < 4 OR NOT EXISTS (SELECT 1 FROM public.wa_profile WHERE key = coalesce(p_brand, 'aviation')) THEN RETURN NULL; END IF;
  INSERT INTO public.wa_unanswered AS u (brand, qkey, question, conversation_id)
  VALUES (coalesce(p_brand, 'aviation'), k, left(btrim(p_text), 500), p_conv)
  ON CONFLICT (brand, qkey) DO UPDATE SET asked = u.asked + 1, question = excluded.question, last_at = now(),
    conversation_id = coalesce(excluded.conversation_id, u.conversation_id),
    state = CASE WHEN u.state = 'answered' THEN 'open' ELSE u.state END     -- answered before but still not answerable: back on the list
  RETURNING id INTO rid;
  RETURN rid;
END $$;

-- =====================================================================================================================
-- 4. Screens
-- =====================================================================================================================
DROP FUNCTION IF EXISTS public.api_wa_knowledge();
CREATE OR REPLACE FUNCTION public.api_wa_knowledge(p_brand text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM crm_private.wa_require(false);
  RETURN jsonb_build_object(
    'items', coalesce((SELECT jsonb_agg(to_jsonb(k) ORDER BY k.brand, k.status DESC, k.category, k.title) FROM public.wa_knowledge k
                        WHERE p_brand IS NULL OR k.brand = p_brand), '[]'),
    'unanswered', (SELECT count(*) FROM public.wa_unanswered u WHERE u.state = 'open' AND (p_brand IS NULL OR u.brand = p_brand)),
    'ai_enabled', (SELECT ai_enabled FROM public.wa_settings WHERE id),
    'ai_providers', (SELECT to_jsonb(ai_providers) FROM public.wa_settings WHERE id),
    'keys', jsonb_build_object('groq', crm_private.wa_secret('groq_key') IS NOT NULL, 'gemini', crm_private.wa_secret('gemini_key') IS NOT NULL));
END $$;

-- Save an answer. From the Unanswered list or the Inbox it also closes that question.
CREATE OR REPLACE FUNCTION public.api_wa_knowledge_save(p jsonb) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE kid uuid := nullif(p ->> 'id', '')::uuid; me uuid := crm_private.current_employee_id();
  qs text[] := (SELECT coalesce(array_agg(DISTINCT left(btrim(x), 300)) FILTER (WHERE btrim(x) <> ''), '{}')
                  FROM jsonb_array_elements_text(CASE WHEN jsonb_typeof(p -> 'questions') = 'array' THEN p -> 'questions' ELSE '[]' END) x);
  uq bigint := nullif(p ->> 'unanswered_id', '')::bigint;
BEGIN
  PERFORM crm_private.wa_require(true);
  IF kid IS NULL THEN
    INSERT INTO public.wa_knowledge (brand, title, content, active, updated_by, category, status, source, questions)
    VALUES (coalesce(nullif(p ->> 'brand', ''), 'aviation'), btrim(p ->> 'title'), btrim(p ->> 'content'), coalesce((p ->> 'active')::boolean, true), me,
            coalesce(nullif(btrim(p ->> 'category'), ''), 'General'), coalesce(nullif(p ->> 'status', ''), 'approved'),
            coalesce(nullif(p ->> 'source', ''), 'team'), qs)
    RETURNING id INTO kid;
  ELSE
    UPDATE public.wa_knowledge SET title = btrim(coalesce(p ->> 'title', title)), content = btrim(coalesce(p ->> 'content', content)),
      active = coalesce((p ->> 'active')::boolean, active), category = coalesce(nullif(btrim(p ->> 'category'), ''), category),
      status = coalesce(nullif(p ->> 'status', ''), status), questions = CASE WHEN p ? 'questions' THEN qs ELSE questions END,
      updated_at = now(), updated_by = me
     WHERE id = kid;
    IF NOT FOUND THEN RAISE EXCEPTION 'Not found' USING ERRCODE = 'PT404'; END IF;
  END IF;
  IF uq IS NOT NULL THEN
    UPDATE public.wa_unanswered SET state = 'answered', knowledge_id = kid WHERE id = uq;
  END IF;
  -- Any open question asked in the same words as one of this answer's example questions is answered now too.
  UPDATE public.wa_unanswered u SET state = 'answered', knowledge_id = kid
   WHERE u.state = 'open' AND u.brand = (SELECT brand FROM public.wa_knowledge WHERE id = kid)
     AND u.qkey IN (SELECT crm_private.wa_qkey(x) FROM unnest(qs || ARRAY[btrim(p ->> 'title')]) x);
  RETURN kid;
END $$;

CREATE OR REPLACE FUNCTION public.api_wa_knowledge_approve(p_ids uuid[]) RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE n int;
BEGIN
  PERFORM crm_private.wa_require(true);
  UPDATE public.wa_knowledge SET status = 'approved', updated_at = now(), updated_by = crm_private.current_employee_id()
   WHERE id = ANY (coalesce(p_ids, '{}')) AND status = 'draft';
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END $$;

CREATE OR REPLACE FUNCTION public.api_wa_unanswered(p_brand text DEFAULT 'aviation') RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM crm_private.wa_require(false);
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id', u.id, 'question', u.question, 'asked', u.asked, 'last_at', u.last_at,
                     'first_at', u.first_at, 'conversation_id', u.conversation_id) ORDER BY u.asked DESC, u.last_at DESC)
                     FROM (SELECT * FROM public.wa_unanswered WHERE state = 'open' AND brand = coalesce(p_brand, 'aviation')
                            ORDER BY asked DESC, last_at DESC LIMIT 200) u), '[]');
END $$;

CREATE OR REPLACE FUNCTION public.api_wa_unanswered_set(p_id bigint, p_state text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM crm_private.wa_require(true);
  IF p_state NOT IN ('open', 'ignored') THEN RAISE EXCEPTION 'Unknown state' USING ERRCODE = 'PT422'; END IF;
  UPDATE public.wa_unanswered SET state = p_state WHERE id = p_id;
END $$;

CREATE OR REPLACE FUNCTION public.api_wa_saved_replies(p_brand text DEFAULT 'aviation') RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM crm_private.wa_require(false);
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id', r.id, 'title', r.title, 'body', r.body) ORDER BY r.sort, r.title)
                     FROM public.wa_saved_reply r WHERE r.brand = coalesce(p_brand, 'aviation')), '[]');
END $$;

-- Anyone who can reply in WhatsApp can keep a saved reply.
CREATE OR REPLACE FUNCTION public.api_wa_saved_reply_save(p jsonb) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE rid uuid := nullif(p ->> 'id', '')::uuid;
BEGIN
  PERFORM crm_private.wa_require(false);
  IF rid IS NULL THEN
    INSERT INTO public.wa_saved_reply (brand, title, body, sort, updated_by)
    VALUES (coalesce(nullif(p ->> 'brand', ''), 'aviation'), btrim(p ->> 'title'), btrim(p ->> 'body'), coalesce((p ->> 'sort')::int, 0),
            crm_private.current_employee_id())
    RETURNING id INTO rid;
  ELSE
    UPDATE public.wa_saved_reply SET title = btrim(coalesce(p ->> 'title', title)), body = btrim(coalesce(p ->> 'body', body)),
      updated_at = now(), updated_by = crm_private.current_employee_id() WHERE id = rid;
    IF NOT FOUND THEN RAISE EXCEPTION 'Not found' USING ERRCODE = 'PT404'; END IF;
  END IF;
  RETURN rid;
END $$;

CREATE OR REPLACE FUNCTION public.api_wa_saved_reply_delete(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM crm_private.wa_require(false);
  DELETE FROM public.wa_saved_reply WHERE id = p_id;
END $$;

-- =====================================================================================================================
-- 5. Removing a template (wa-admin: check, delete in Meta, then here)
-- =====================================================================================================================
CREATE OR REPLACE FUNCTION public.svc_wa_template_remove(p_id uuid, p_check_only boolean DEFAULT true) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE t public.wa_template;
BEGIN
  SELECT * INTO t FROM public.wa_template WHERE id = p_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Template not found' USING ERRCODE = 'PT404'; END IF;
  IF EXISTS (SELECT 1 FROM public.wa_settings s, jsonb_each_text(s.templates) e WHERE s.id AND e.value = t.name) THEN
    RAISE EXCEPTION '% is in use (welcome or a follow-up). Choose another template for that step in Settings first.', t.name USING ERRCODE = 'PT422';
  END IF;
  IF NOT p_check_only THEN DELETE FROM public.wa_template WHERE id = p_id; END IF;
  RETURN jsonb_build_object('name', t.name, 'waba_id', t.waba_id, 'brand', t.brand, 'meta_id', t.meta_id, 'meta_status', t.meta_status);
END $$;

-- =====================================================================================================================
-- 6. Rights
-- =====================================================================================================================
REVOKE ALL ON FUNCTION crm_private.wa_qkey(text) FROM PUBLIC;
DO $$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY['svc_wa_ai_config(text, boolean)', 'svc_wa_knowledge_used(uuid[])', 'svc_wa_unanswered(text, text, uuid)',
    'svc_wa_template_remove(uuid, boolean)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO service_role', f);
  END LOOP;
  FOREACH f IN ARRAY ARRAY['api_wa_knowledge(text)', 'api_wa_knowledge_save(jsonb)', 'api_wa_knowledge_approve(uuid[])',
    'api_wa_unanswered(text)', 'api_wa_unanswered_set(bigint, text)', 'api_wa_saved_replies(text)', 'api_wa_saved_reply_save(jsonb)',
    'api_wa_saved_reply_delete(uuid)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO authenticated, service_role', f);
  END LOOP;
END $$;
