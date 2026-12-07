-- MEBAA 160: one tailored India offer per industry (all industries on the MEBAA form), industry tag on every company,
-- and a "Use industry template" draft. Data (industries + the full exhibitor list) comes in 160b_mebaa_industries_seed.sql.
-- Needs 159_mebaa.sql. Safe to run twice. Undo: 160_mebaa_industries_down.sql.

CREATE TABLE IF NOT EXISTS public.mebaa_industries (
  key text PRIMARY KEY CHECK (key ~ '^[a-z_]+$'),
  label text NOT NULL,
  tier text NOT NULL CHECK (tier IN ('A – Setup', 'B – Sell via us', 'C – Support', 'D – Relationship')),
  sort int NOT NULL DEFAULT 0,
  offer text NOT NULL,
  subject text NOT NULL,
  intro text NOT NULL,
  head text NOT NULL,
  bullets jsonb NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(bullets) = 'array'),
  experience text NOT NULL DEFAULT '',
  updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.mebaa_industries ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.mebaa_industries FROM anon, authenticated;
GRANT ALL ON public.mebaa_industries TO service_role;
DROP TRIGGER IF EXISTS mebaa_industries_touch ON public.mebaa_industries;
CREATE TRIGGER mebaa_industries_touch BEFORE UPDATE ON public.mebaa_industries FOR EACH ROW EXECUTE FUNCTION crm_private.mebaa_touch();

ALTER TABLE public.mebaa_companies ADD COLUMN IF NOT EXISTS industry text REFERENCES public.mebaa_industries(key) ON UPDATE CASCADE;
ALTER TABLE public.mebaa_companies ADD COLUMN IF NOT EXISTS industry_checked boolean NOT NULL DEFAULT true;
ALTER TABLE public.mebaa_companies ADD COLUMN IF NOT EXISTS country text;
ALTER TABLE public.mebaa_companies ADD COLUMN IF NOT EXISTS website text;
ALTER TABLE public.mebaa_companies ADD COLUMN IF NOT EXISTS exhibitor boolean NOT NULL DEFAULT false;
CREATE INDEX IF NOT EXISTS mebaa_companies_industry ON public.mebaa_companies (industry);

CREATE OR REPLACE FUNCTION crm_private.mebaa_row(c public.mebaa_companies) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT jsonb_build_object('id', c.id, 'list_no', c.list_no, 'company', c.company, 'category', c.category, 'tier', c.tier,
    'priority', c.priority, 'contact_name', c.contact_name, 'contact_email', c.contact_email, 'contact_phone', c.contact_phone,
    'stand', c.stand, 'stage', c.stage, 'next_step', c.next_step, 'subject', c.subject, 'note', c.note,
    'first_sent_at', c.first_sent_at, 'followup1_due', c.followup1_due, 'followup1_sent_at', c.followup1_sent_at,
    'followup2_due', c.followup2_due, 'followup2_sent_at', c.followup2_sent_at, 'do_not_contact', c.do_not_contact,
    'dnc_suggested', c.dnc_suggested, 'last_reply_at', c.last_reply_at, 'updated_at', c.updated_at,
    'industry', c.industry, 'industry_checked', c.industry_checked, 'country', c.country, 'website', c.website, 'exhibitor', c.exhibitor)
$$;

-- Builds the first email for a company from its industry template. Nothing is saved.
CREATE OR REPLACE FUNCTION crm_private.mebaa_compose(p_company text, p_industry text, p_stand text, p_exhibitor boolean) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE i public.mebaa_industries; opening text; bl text; nl2 text := E'\n\n';
BEGIN
  SELECT * INTO i FROM public.mebaa_industries WHERE key = coalesce(p_industry, 'other');
  IF NOT FOUND THEN SELECT * INTO i FROM public.mebaa_industries WHERE key = 'other'; END IF;
  IF NOT FOUND THEN RAISE EXCEPTION 'No industry templates yet' USING ERRCODE = 'PT404'; END IF;
  IF p_exhibitor THEN
    opening := 'I saw that ' || p_company || ' is exhibiting at MEBAA Show 2026'
      || CASE WHEN coalesce(p_stand, '') ~ '^[A-Z]{0,2}[0-9]' THEN ' (stand ' || p_stand || ')' ELSE '' END
      || ', and I would like to share how we could help you grow in India.';
  ELSE
    opening := 'Ahead of MEBAA Show 2026 in Dubai, I would like to share how we could help ' || p_company || ' grow in India.';
  END IF;
  SELECT string_agg('• ' || replace(b, '{c}', p_company), E'\n' ORDER BY n) INTO bl
    FROM jsonb_array_elements_text(i.bullets) WITH ORDINALITY AS t(b, n);
  RETURN jsonb_build_object('industry', i.key,
    'subject', replace(i.subject, '{c}', p_company),
    'body', 'Dear ' || p_company || ' Team,' || nl2 || opening || nl2
      || 'I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. ' || replace(i.intro, '{c}', p_company) || nl2
      || replace(i.head, '{c}', p_company) || coalesce(E'\n' || bl, '') || nl2
      || CASE WHEN coalesce(i.experience, '') <> '' THEN i.experience || nl2 ELSE '' END
      || 'I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.' || nl2
      || coalesce(crm_private.mebaa_setting('signature') #>> '{}', ''));
END $$;

CREATE OR REPLACE FUNCTION public.api_mebaa_board() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE snd jsonb := crm_private.mebaa_setting('sender');
BEGIN
  PERFORM crm_private.mebaa_require();
  RETURN jsonb_build_object(
    'companies', coalesce((SELECT jsonb_agg(crm_private.mebaa_row(c) ORDER BY c.list_no) FROM public.mebaa_companies c), '[]'),
    'meetings', coalesce((SELECT jsonb_agg(jsonb_build_object('id', m.id, 'company_id', m.company_id, 'company', c.company,
        'meet_date', m.meet_date, 'start_time', to_char(m.start_time, 'HH24:MI'), 'duration_min', m.duration_min, 'location', m.location,
        'status', m.status, 'notes', m.notes, 'updated_at', m.updated_at) ORDER BY m.meet_date, m.start_time)
      FROM public.mebaa_meetings m LEFT JOIN public.mebaa_companies c ON c.id = m.company_id), '[]'),
    'sent_last_hour', (SELECT count(*) FROM public.mebaa_email_log WHERE status IN ('sending', 'sent') AND sent_at > now() - interval '1 hour'),
    'settings', jsonb_build_object(
      'sender', jsonb_build_object('host', snd->>'host', 'username', snd->>'username', 'from_name', snd->>'from_name',
                                   'reply_to', snd->>'reply_to', 'sent_folder', snd->>'sent_folder'),
      'password', crm_private.mebaa_secret_meta(),
      'append_to_sent', crm_private.mebaa_setting('append_to_sent'),
      'throttle_seconds', crm_private.mebaa_setting('throttle_seconds'),
      'max_per_hour', crm_private.mebaa_setting('max_per_hour')),
    'today_ist', crm_private.mebaa_today_ist(),
    'today_dubai', (now() AT TIME ZONE 'Asia/Dubai')::date,
    'industries', coalesce((SELECT jsonb_agg(jsonb_build_object('key', i.key, 'label', i.label, 'tier', i.tier, 'offer', i.offer) ORDER BY i.sort)
      FROM public.mebaa_industries i), '[]'),
    'access', public.api_mebaa_access(),
    'at', now());
END $$;

CREATE OR REPLACE FUNCTION public.api_mebaa_company_save(p_id bigint, p_patch jsonb, p_expected timestamptz DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE c public.mebaa_companies; k text;
BEGIN
  PERFORM crm_private.mebaa_require();
  SELECT * INTO c FROM public.mebaa_companies WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Company not found' USING ERRCODE = 'PT404'; END IF;
  IF p_expected IS NOT NULL AND date_trunc('milliseconds', c.updated_at) <> date_trunc('milliseconds', p_expected) THEN
    RAISE EXCEPTION 'Someone changed this company a moment ago. Refresh to see it.' USING ERRCODE = 'PT409';
  END IF;
  FOR k IN SELECT jsonb_object_keys(coalesce(p_patch, '{}')) LOOP
    IF k NOT IN ('contact_name', 'contact_email', 'contact_phone', 'stand', 'stage', 'next_step', 'note', 'do_not_contact',
                 'dnc_suggested', 'subject', 'body', 'owner_id', 'industry', 'country', 'website') THEN
      RAISE EXCEPTION 'Unknown field %', k USING ERRCODE = 'PT422';
    END IF;
    IF k IN ('subject', 'body', 'owner_id') THEN PERFORM crm_private.mebaa_require(true); END IF;
  END LOOP;
  IF p_patch ? 'stage' AND (p_patch->>'stage') NOT IN ('to_email', 'emailed', 'replied', 'meeting', 'proposal', 'signed', 'not_interested') THEN
    RAISE EXCEPTION 'Unknown stage' USING ERRCODE = 'PT422';
  END IF;
  IF p_patch ? 'industry' AND NOT EXISTS (SELECT 1 FROM public.mebaa_industries WHERE key = p_patch->>'industry') THEN
    RAISE EXCEPTION 'Unknown industry' USING ERRCODE = 'PT422';
  END IF;
  IF p_patch ? 'subject' AND coalesce(trim(p_patch->>'subject'), '') = '' THEN RAISE EXCEPTION 'The subject cannot be empty' USING ERRCODE = 'PT422'; END IF;
  IF p_patch ? 'body' AND coalesce(trim(p_patch->>'body'), '') = '' THEN RAISE EXCEPTION 'The email text cannot be empty' USING ERRCODE = 'PT422'; END IF;
  UPDATE public.mebaa_companies SET
    contact_name = CASE WHEN p_patch ? 'contact_name' THEN nullif(trim(p_patch->>'contact_name'), '') ELSE contact_name END,
    contact_email = CASE WHEN p_patch ? 'contact_email' THEN crm_private.mebaa_clean_email(p_patch->>'contact_email') ELSE contact_email END,
    contact_phone = CASE WHEN p_patch ? 'contact_phone' THEN nullif(trim(p_patch->>'contact_phone'), '') ELSE contact_phone END,
    stand = CASE WHEN p_patch ? 'stand' THEN nullif(trim(p_patch->>'stand'), '') ELSE stand END,
    stage = CASE WHEN p_patch ? 'stage' THEN p_patch->>'stage' ELSE stage END,
    next_step = CASE WHEN p_patch ? 'next_step' THEN nullif(trim(p_patch->>'next_step'), '') ELSE next_step END,
    note = CASE WHEN p_patch ? 'note' THEN nullif(trim(p_patch->>'note'), '') ELSE note END,
    do_not_contact = CASE WHEN p_patch ? 'do_not_contact' THEN coalesce((p_patch->>'do_not_contact')::boolean, false) ELSE do_not_contact END,
    dnc_suggested = CASE WHEN p_patch ? 'do_not_contact' THEN false
                         WHEN p_patch ? 'dnc_suggested' THEN coalesce((p_patch->>'dnc_suggested')::boolean, false) ELSE dnc_suggested END,
    subject = CASE WHEN p_patch ? 'subject' THEN trim(p_patch->>'subject') ELSE subject END,
    body = CASE WHEN p_patch ? 'body' THEN p_patch->>'body' ELSE body END,
    owner_id = CASE WHEN p_patch ? 'owner_id' THEN nullif(p_patch->>'owner_id', '')::uuid ELSE owner_id END,
    industry = CASE WHEN p_patch ? 'industry' THEN p_patch->>'industry' ELSE industry END,
    industry_checked = CASE WHEN p_patch ? 'industry' THEN true ELSE industry_checked END,
    country = CASE WHEN p_patch ? 'country' THEN nullif(trim(p_patch->>'country'), '') ELSE country END,
    website = CASE WHEN p_patch ? 'website' THEN nullif(trim(p_patch->>'website'), '') ELSE website END
  WHERE id = p_id RETURNING * INTO c;
  RETURN crm_private.mebaa_row(c);
END $$;

-- All industries with their full templates and how many companies use each.
CREATE OR REPLACE FUNCTION public.api_mebaa_industries() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM crm_private.mebaa_require();
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('key', i.key, 'label', i.label, 'tier', i.tier, 'offer', i.offer,
      'subject', i.subject, 'intro', i.intro, 'head', i.head, 'bullets', i.bullets, 'experience', i.experience, 'updated_at', i.updated_at,
      'companies', (SELECT count(*) FROM public.mebaa_companies c WHERE c.industry = i.key)) ORDER BY i.sort)
    FROM public.mebaa_industries i), '[]');
END $$;

-- Edit one industry's offer and template (manage).
CREATE OR REPLACE FUNCTION public.api_mebaa_industry_save(p_key text, p_patch jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE k text; i public.mebaa_industries;
BEGIN
  PERFORM crm_private.mebaa_require(true);
  SELECT * INTO i FROM public.mebaa_industries WHERE key = p_key FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Industry not found' USING ERRCODE = 'PT404'; END IF;
  FOR k IN SELECT jsonb_object_keys(coalesce(p_patch, '{}')) LOOP
    IF k NOT IN ('offer', 'subject', 'intro', 'head', 'bullets', 'experience') THEN
      RAISE EXCEPTION 'Unknown field %', k USING ERRCODE = 'PT422';
    END IF;
    IF k = 'bullets' THEN
      IF jsonb_typeof(p_patch->'bullets') <> 'array'
         OR EXISTS (SELECT 1 FROM jsonb_array_elements(p_patch->'bullets') e WHERE jsonb_typeof(e) <> 'string' OR trim(e #>> '{}') = '') THEN
        RAISE EXCEPTION 'Points must be a list of lines' USING ERRCODE = 'PT422';
      END IF;
    ELSIF k <> 'experience' AND coalesce(trim(p_patch->>k), '') = '' THEN
      RAISE EXCEPTION '% cannot be empty', initcap(k) USING ERRCODE = 'PT422';
    END IF;
  END LOOP;
  UPDATE public.mebaa_industries SET
    offer = CASE WHEN p_patch ? 'offer' THEN trim(p_patch->>'offer') ELSE offer END,
    subject = CASE WHEN p_patch ? 'subject' THEN trim(p_patch->>'subject') ELSE subject END,
    intro = CASE WHEN p_patch ? 'intro' THEN trim(p_patch->>'intro') ELSE intro END,
    head = CASE WHEN p_patch ? 'head' THEN trim(p_patch->>'head') ELSE head END,
    bullets = CASE WHEN p_patch ? 'bullets' THEN (SELECT coalesce(jsonb_agg(to_jsonb(trim(e #>> '{}'))), '[]') FROM jsonb_array_elements(p_patch->'bullets') e) ELSE bullets END,
    experience = CASE WHEN p_patch ? 'experience' THEN coalesce(trim(p_patch->>'experience'), '') ELSE experience END
  WHERE key = p_key RETURNING * INTO i;
  RETURN jsonb_build_object('key', i.key, 'updated_at', i.updated_at);
END $$;

-- A fresh first email for one company from an industry template (manage). Not saved: the screen shows it,
-- and Save goes through api_mebaa_company_save. p_industry lets the screen preview another industry.
CREATE OR REPLACE FUNCTION public.api_mebaa_draft(p_id bigint, p_industry text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE c public.mebaa_companies;
BEGIN
  PERFORM crm_private.mebaa_require(true);
  SELECT * INTO c FROM public.mebaa_companies WHERE id = p_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Company not found' USING ERRCODE = 'PT404'; END IF;
  RETURN crm_private.mebaa_compose(c.company, coalesce(p_industry, c.industry), c.stand, c.exhibitor);
END $$;

DO $$
DECLARE f regprocedure;
BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
            WHERE n.nspname = 'public' AND p.proname LIKE 'api\_mebaa\_%' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', f);
  END LOOP;
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
            WHERE n.nspname = 'crm_private' AND p.proname LIKE 'mebaa\_%' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
  END LOOP;
END $$;
