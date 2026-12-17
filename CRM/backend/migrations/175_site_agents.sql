-- 175 Site agents: AI blog agents per website in Google › Website.
-- Manual ON/OFF per site, review modes (auto / manual approval / timed review window), a guarded
-- state machine so nothing reaches the public site without a valid approval, a public read view,
-- and service RPCs for the weekly agent (token-checked, called through the crm-blog-agent function).
-- Safe to run more than once.

-- ---------------------------------------------------------------- settings (one row per site)
CREATE TABLE IF NOT EXISTS public.site_agent_settings (
  site_id            uuid PRIMARY KEY REFERENCES public.web_site(id) ON DELETE RESTRICT,
  enabled            boolean NOT NULL DEFAULT false,
  approval_mode      text NOT NULL DEFAULT 'manual',
  review_hours       int  NOT NULL DEFAULT 24,
  approver_id        uuid REFERENCES public.employee(id) ON DELETE SET NULL,
  new_posts_per_week int  NOT NULL DEFAULT 1,
  refreshes_per_week int  NOT NULL DEFAULT 1,
  languages          text[] NOT NULL DEFAULT '{en}',
  run_day            text NOT NULL DEFAULT 'sun',
  publish_time_ist   time NOT NULL DEFAULT '07:00',
  topic_focus        text,
  banned_topics      text,
  house_rules        text,
  compliance_profile text NOT NULL DEFAULT 'standard',
  revalidate_url     text,
  updated_at         timestamptz NOT NULL DEFAULT now(),
  updated_by         uuid
);

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'site_agent_settings_rules') THEN
    ALTER TABLE public.site_agent_settings ADD CONSTRAINT site_agent_settings_rules CHECK (
      approval_mode IN ('auto', 'manual', 'timed')
      AND review_hours BETWEEN 1 AND 168
      AND new_posts_per_week BETWEEN 0 AND 7
      AND refreshes_per_week BETWEEN 0 AND 7
      AND cardinality(languages) >= 1 AND languages <@ ARRAY['en', 'hi']::text[]
      AND run_day IN ('mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun')
      AND compliance_profile IN ('standard', 'bci_rule36')
      AND (revalidate_url IS NULL OR revalidate_url ~ '^https://')
      -- Bar Council profile: never publish without a review step (manual approval or the timed window).
      AND (compliance_profile <> 'bci_rule36' OR approval_mode IN ('manual', 'timed'))
      AND length(coalesce(topic_focus, '') || coalesce(banned_topics, '') || coalesce(house_rules, '')) <= 20000
    );
  END IF;
END $$;

-- ---------------------------------------------------------------- topic ideas
CREATE TABLE IF NOT EXISTS public.topic_ideas (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  site_id         uuid NOT NULL REFERENCES public.web_site(id) ON DELETE RESTRICT,
  title           text NOT NULL CHECK (length(title) BETWEEN 3 AND 200),
  primary_keyword text CHECK (length(primary_keyword) <= 120),
  search_intent   text CHECK (length(search_intent) <= 40),
  evidence        jsonb NOT NULL DEFAULT '{}'::jsonb,
  score           int CHECK (score BETWEEN 0 AND 100),
  status          text NOT NULL DEFAULT 'new' CHECK (status IN ('new', 'chosen', 'rejected', 'done')),
  created_at      timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS topic_ideas_site ON public.topic_ideas (site_id, status, created_at DESC);
CREATE UNIQUE INDEX IF NOT EXISTS topic_ideas_site_kw ON public.topic_ideas (site_id, lower(primary_keyword)) WHERE primary_keyword IS NOT NULL AND status <> 'rejected';

-- ---------------------------------------------------------------- posts (working copy)
CREATE TABLE IF NOT EXISTS public.blog_posts (
  id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  site_id            uuid NOT NULL REFERENCES public.web_site(id) ON DELETE RESTRICT,
  idea_id            uuid REFERENCES public.topic_ideas(id) ON DELETE SET NULL,
  slug               text NOT NULL,
  lang               text NOT NULL DEFAULT 'en',
  translation_of     uuid REFERENCES public.blog_posts(id) ON DELETE SET NULL,
  title              text NOT NULL,
  meta_description   text,
  h1                 text,
  body_md            text NOT NULL DEFAULT '',
  faqs               jsonb NOT NULL DEFAULT '[]'::jsonb,
  sources            jsonb NOT NULL DEFAULT '[]'::jsonb,
  author_name        text,
  reviewer_slug      text,
  primary_keyword    text,
  internal_links     jsonb NOT NULL DEFAULT '[]'::jsonb,
  schema_jsonld      jsonb,
  status             text NOT NULL DEFAULT 'draft',
  checks             jsonb NOT NULL DEFAULT '[]'::jsonb,
  note               text,
  review_deadline    timestamptz,
  viewed_by_approver_at timestamptz,
  publish_at         timestamptz,
  published_at       timestamptz,
  content_updated_at timestamptz NOT NULL DEFAULT now(),
  approved_by        uuid REFERENCES public.employee(id) ON DELETE SET NULL,
  approved_at        timestamptz,
  approval_kind      text,
  approved_hash      text,
  version            int NOT NULL DEFAULT 1,
  created_at         timestamptz NOT NULL DEFAULT now(),
  updated_at         timestamptz NOT NULL DEFAULT now(),
  UNIQUE (site_id, slug, lang)
);
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'blog_posts_rules') THEN
    ALTER TABLE public.blog_posts ADD CONSTRAINT blog_posts_rules CHECK (
      slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$' AND length(slug) <= 90
      AND lang IN ('en', 'hi')
      AND length(title) BETWEEN 1 AND 200
      AND length(coalesce(meta_description, '')) <= 200
      AND length(coalesce(h1, '')) <= 200
      AND length(body_md) <= 200000
      AND jsonb_typeof(faqs) = 'array' AND jsonb_typeof(sources) = 'array' AND jsonb_typeof(checks) = 'array'
      AND status IN ('draft', 'checks_failed', 'awaiting_approval', 'scheduled', 'live', 'needs_refresh', 'archived')
      AND (approval_kind IS NULL OR approval_kind IN ('manual', 'timeout', 'auto'))
      AND length(coalesce(note, '')) <= 4000
    );
  END IF;
END $$;
CREATE INDEX IF NOT EXISTS blog_posts_site ON public.blog_posts (site_id, status, updated_at DESC);
CREATE INDEX IF NOT EXISTS blog_posts_due ON public.blog_posts (publish_at) WHERE status = 'scheduled';
CREATE INDEX IF NOT EXISTS blog_posts_review ON public.blog_posts (review_deadline) WHERE status = 'awaiting_approval';

-- What is actually on the website: a snapshot copied at publish time, so edits and refreshes of a
-- live post never change the public page until they are approved and published.
CREATE TABLE IF NOT EXISTS public.blog_published (
  post_id            uuid PRIMARY KEY REFERENCES public.blog_posts(id) ON DELETE CASCADE,
  site_id            uuid NOT NULL REFERENCES public.web_site(id) ON DELETE RESTRICT,
  slug               text NOT NULL,
  lang               text NOT NULL,
  translation_of     uuid,
  title              text NOT NULL,
  meta_description   text,
  h1                 text,
  body_md            text NOT NULL,
  faqs               jsonb NOT NULL,
  sources            jsonb NOT NULL,
  author_name        text,
  reviewer_name      text,
  schema_jsonld      jsonb,
  published_at       timestamptz NOT NULL,
  content_updated_at timestamptz NOT NULL,
  version            int NOT NULL,
  UNIQUE (site_id, slug, lang)
);

CREATE TABLE IF NOT EXISTS public.blog_post_versions (
  post_id    uuid NOT NULL REFERENCES public.blog_posts(id) ON DELETE CASCADE,
  version    int  NOT NULL,
  title      text NOT NULL,
  meta_description text,
  body_md    text NOT NULL,
  faqs       jsonb NOT NULL,
  saved_by   uuid,
  saved_via  text NOT NULL DEFAULT 'crm',
  saved_at   timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (post_id, version)
);

CREATE TABLE IF NOT EXISTS public.blog_redirects (
  site_id    uuid NOT NULL REFERENCES public.web_site(id) ON DELETE CASCADE,
  lang       text NOT NULL DEFAULT 'en',
  from_slug  text NOT NULL,
  to_slug    text,            -- NULL = gone (410)
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (site_id, lang, from_slug)
);

CREATE TABLE IF NOT EXISTS public.weekly_reports (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  site_id         uuid NOT NULL REFERENCES public.web_site(id) ON DELETE CASCADE,
  week_start      date NOT NULL,
  traffic         jsonb NOT NULL DEFAULT '{}'::jsonb,
  leads           int,
  posts_published int,
  wins            text,
  issues          text,
  next_actions    text,
  created_at      timestamptz NOT NULL DEFAULT now(),
  UNIQUE (site_id, week_start)
);

-- The agent log reuses web_run (the existing Website job log).
ALTER TABLE public.web_run ADD COLUMN IF NOT EXISTS agent   text;
ALTER TABLE public.web_run ADD COLUMN IF NOT EXISTS summary text;
ALTER TABLE public.web_run ADD COLUMN IF NOT EXISTS details jsonb;
ALTER TABLE public.web_run ADD COLUMN IF NOT EXISTS run_key text;
CREATE UNIQUE INDEX IF NOT EXISTS web_run_run_key ON public.web_run (run_key) WHERE run_key IS NOT NULL;

-- ---------------------------------------------------------------- helpers
CREATE OR REPLACE FUNCTION crm_private.blog_hash(p public.blog_posts)
RETURNS text LANGUAGE sql IMMUTABLE SET search_path TO '' AS $$
  SELECT md5(coalesce(p.title, '') || chr(1) || coalesce(p.meta_description, '') || chr(1) || coalesce(p.h1, '') || chr(1)
    || coalesce(p.body_md, '') || chr(1) || coalesce(p.faqs::text, '') || chr(1) || coalesce(p.sources::text, ''))
$$;

CREATE OR REPLACE FUNCTION crm_private.blog_is_approver(p_site uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT crm_private.is_admin() OR EXISTS (
    SELECT 1 FROM public.site_agent_settings s WHERE s.site_id = p_site AND s.approver_id = crm_private.current_employee_id())
$$;

-- Guarded state machine. Approval fields and the move to scheduled/live are only possible inside
-- the approve RPC, the timed-review tick or the publisher (flags set with set_config in those functions).
CREATE OR REPLACE FUNCTION crm_private.blog_posts_guard()
RETURNS trigger LANGUAGE plpgsql SET search_path TO '' AS $$
DECLARE
  st       public.site_agent_settings;
  approving boolean := coalesce(current_setting('crm.blog_approving', true), '') = 'on';
  publishing boolean := coalesce(current_setting('crm.blog_publishing', true), '') = 'on';
  h text := crm_private.blog_hash(NEW);
  changed boolean;
BEGIN
  SELECT * INTO st FROM public.site_agent_settings WHERE site_id = NEW.site_id;
  NEW.updated_at := now();

  IF TG_OP = 'UPDATE' THEN
    IF NEW.site_id <> OLD.site_id THEN RAISE EXCEPTION 'A post cannot move to another website' USING ERRCODE = 'PT400'; END IF;
    changed := h IS DISTINCT FROM crm_private.blog_hash(OLD);
    IF changed THEN
      NEW.version := OLD.version + 1;
      NEW.content_updated_at := now();
    END IF;
    IF NOT approving AND (NEW.approved_by IS DISTINCT FROM OLD.approved_by OR NEW.approved_at IS DISTINCT FROM OLD.approved_at
        OR NEW.approval_kind IS DISTINCT FROM OLD.approval_kind OR NEW.approved_hash IS DISTINCT FROM OLD.approved_hash) THEN
      RAISE EXCEPTION 'Approval can only be given with the Approve button' USING ERRCODE = 'PT403';
    END IF;
  ELSE
    IF NOT approving AND (NEW.approved_by IS NOT NULL OR NEW.approved_at IS NOT NULL OR NEW.approval_kind IS NOT NULL OR NEW.approved_hash IS NOT NULL) THEN
      RAISE EXCEPTION 'Approval can only be given with the Approve button' USING ERRCODE = 'PT403';
    END IF;
    NEW.version := 1;
  END IF;

  -- Any content change after approval cancels the approval.
  IF NEW.approved_hash IS NOT NULL AND NEW.approved_hash <> h THEN
    NEW.approved_by := NULL; NEW.approved_at := NULL; NEW.approval_kind := NULL; NEW.approved_hash := NULL;
    IF NEW.status = 'scheduled' THEN NEW.status := 'awaiting_approval'; END IF;
  END IF;

  IF NEW.status = 'live' AND (TG_OP = 'INSERT' OR OLD.status <> 'live') AND NOT publishing THEN
    RAISE EXCEPTION 'Only the publisher can make a post live' USING ERRCODE = 'PT403';
  END IF;

  IF NEW.status = 'scheduled' AND (TG_OP = 'INSERT' OR OLD.status <> 'scheduled' OR changed) THEN
    IF NOT coalesce(NEW.approved_hash = h, false) THEN
      RAISE EXCEPTION 'This post needs approval before it can be scheduled' USING ERRCODE = 'PT403';
    END IF;
  END IF;

  IF NEW.status = 'awaiting_approval' AND (TG_OP = 'INSERT' OR OLD.status <> 'awaiting_approval' OR changed) THEN
    NEW.review_deadline := CASE WHEN st.approval_mode = 'timed' THEN now() + make_interval(hours => st.review_hours) END;
    NEW.viewed_by_approver_at := NULL;
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS blog_posts_guard ON public.blog_posts;
CREATE TRIGGER blog_posts_guard BEFORE INSERT OR UPDATE ON public.blog_posts FOR EACH ROW EXECUTE FUNCTION crm_private.blog_posts_guard();

CREATE OR REPLACE FUNCTION crm_private.blog_posts_version()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF TG_OP = 'INSERT' OR NEW.version <> OLD.version THEN
    INSERT INTO public.blog_post_versions (post_id, version, title, meta_description, body_md, faqs, saved_by, saved_via)
    VALUES (NEW.id, NEW.version, NEW.title, NEW.meta_description, NEW.body_md, NEW.faqs, crm_private.current_employee_id(),
            coalesce(nullif(current_setting('crm.blog_via', true), ''), 'crm'))
    ON CONFLICT (post_id, version) DO NOTHING;
  END IF;
  RETURN NULL;
END $$;
DROP TRIGGER IF EXISTS blog_posts_version ON public.blog_posts;
CREATE TRIGGER blog_posts_version AFTER INSERT OR UPDATE ON public.blog_posts FOR EACH ROW EXECUTE FUNCTION crm_private.blog_posts_version();

-- Compliance profile: Admin only, and every change goes to the audit log.
CREATE OR REPLACE FUNCTION crm_private.site_agent_settings_guard()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF TG_OP = 'UPDATE' AND NEW.compliance_profile IS DISTINCT FROM OLD.compliance_profile THEN
    IF crm_private.current_employee_id() IS NOT NULL AND NOT crm_private.is_admin() THEN
      RAISE EXCEPTION 'Only Admin can change the compliance profile' USING ERRCODE = 'PT403';
    END IF;
    INSERT INTO public.audit_log (id, actor, action, entity, ts, payload)
    VALUES (gen_random_uuid(), crm_private.current_employee_id(), 'site_agent.compliance_profile', NEW.site_id::text, now(),
            jsonb_build_object('from', OLD.compliance_profile, 'to', NEW.compliance_profile));
  END IF;
  NEW.updated_at := now();
  NEW.updated_by := coalesce(crm_private.current_employee_id(), NEW.updated_by);
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS site_agent_settings_guard ON public.site_agent_settings;
CREATE TRIGGER site_agent_settings_guard BEFORE INSERT OR UPDATE ON public.site_agent_settings FOR EACH ROW EXECUTE FUNCTION crm_private.site_agent_settings_guard();

-- ---------------------------------------------------------------- access
ALTER TABLE public.site_agent_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.topic_ideas        ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.blog_posts         ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.blog_published     ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.blog_post_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.blog_redirects     ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.weekly_reports     ENABLE ROW LEVEL SECURITY;
-- Staff read; every write goes through the RPCs below (no direct table writes from the browser).
DROP POLICY IF EXISTS site_agent_settings_read ON public.site_agent_settings;
CREATE POLICY site_agent_settings_read ON public.site_agent_settings FOR SELECT TO authenticated USING (crm_private.web_can_view());
DROP POLICY IF EXISTS topic_ideas_read ON public.topic_ideas;
CREATE POLICY topic_ideas_read ON public.topic_ideas FOR SELECT TO authenticated USING (crm_private.web_can_view());
DROP POLICY IF EXISTS blog_posts_read ON public.blog_posts;
CREATE POLICY blog_posts_read ON public.blog_posts FOR SELECT TO authenticated USING (crm_private.web_can_view());
DROP POLICY IF EXISTS blog_post_versions_read ON public.blog_post_versions;
CREATE POLICY blog_post_versions_read ON public.blog_post_versions FOR SELECT TO authenticated USING (crm_private.web_can_view());
DROP POLICY IF EXISTS weekly_reports_read ON public.weekly_reports;
CREATE POLICY weekly_reports_read ON public.weekly_reports FOR SELECT TO authenticated USING (crm_private.web_can_view());
REVOKE ALL ON public.site_agent_settings, public.topic_ideas, public.blog_posts, public.blog_published,
  public.blog_post_versions, public.blog_redirects, public.weekly_reports FROM anon;
REVOKE INSERT, UPDATE, DELETE ON public.site_agent_settings, public.topic_ideas, public.blog_posts, public.blog_published,
  public.blog_post_versions, public.blog_redirects, public.weekly_reports FROM authenticated;

-- Public view for the websites: only what the page shows.
CREATE OR REPLACE VIEW public.blog_public AS
  SELECT p.site_id, p.slug, p.lang, t.slug AS translation_slug, t.lang AS translation_lang,
         p.title, p.meta_description, p.h1, p.body_md, p.faqs, p.sources, p.author_name, p.reviewer_name,
         p.schema_jsonld, p.published_at, p.content_updated_at
  FROM public.blog_published p
  LEFT JOIN public.blog_published t ON t.post_id = p.translation_of
  JOIN public.blog_posts bp ON bp.id = p.post_id AND bp.status <> 'archived';
CREATE OR REPLACE VIEW public.blog_public_redirects AS SELECT site_id, lang, from_slug, to_slug FROM public.blog_redirects;
GRANT SELECT ON public.blog_public, public.blog_public_redirects TO anon, authenticated;

-- ---------------------------------------------------------------- seed (never overwrites edited settings)
INSERT INTO public.site_agent_settings (site_id) SELECT id FROM public.web_site ON CONFLICT (site_id) DO NOTHING;
UPDATE public.site_agent_settings s SET compliance_profile = 'bci_rule36', approval_mode = 'timed', review_hours = 24
  FROM public.web_site w
  WHERE w.id = s.site_id AND w.url ILIKE '%legalgroup.in%' AND s.compliance_profile = 'standard' AND s.approval_mode = 'manual'
    AND s.updated_by IS NULL;

-- New websites added later get a settings row automatically (OFF by default).
CREATE OR REPLACE FUNCTION crm_private.web_site_agent_row()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  INSERT INTO public.site_agent_settings (site_id) VALUES (NEW.id) ON CONFLICT (site_id) DO NOTHING;
  RETURN NULL;
END $$;
DROP TRIGGER IF EXISTS web_site_agent_row ON public.web_site;
CREATE TRIGGER web_site_agent_row AFTER INSERT ON public.web_site FOR EACH ROW EXECUTE FUNCTION crm_private.web_site_agent_row();

-- ---------------------------------------------------------------- staff RPCs
CREATE OR REPLACE FUNCTION public.api_blog_settings(p_site uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v uuid := crm_private.web_site_id(p_site);
BEGIN
  IF NOT crm_private.web_can_view() THEN RAISE EXCEPTION 'No access to Website' USING ERRCODE = 'PT403'; END IF;
  RETURN (
    SELECT jsonb_build_object(
      'settings', to_jsonb(s) - 'revalidate_url' || jsonb_build_object('has_revalidate', s.revalidate_url IS NOT NULL),
      'is_admin', crm_private.is_admin(),
      'can_edit', crm_private.web_can_run(),
      'is_approver', crm_private.blog_is_approver(v),
      'approvers', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'name', e.name, 'department', e.department) ORDER BY e.name), '[]')
                    FROM public.employee e WHERE e.department::text IN ('Admin', 'Sales', 'IT') AND coalesce(e.active, true)),
      'reviewers', (SELECT coalesce(jsonb_agg(jsonb_build_object('slug', r.slug, 'name', r.name) ORDER BY r.sort, r.name), '[]')
                    FROM public.web_reviewer r WHERE r.site_id = v))
    FROM public.site_agent_settings s WHERE s.site_id = v);
END $$;

CREATE OR REPLACE FUNCTION public.api_blog_settings_save(p_site uuid, p jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v uuid := crm_private.web_site_id(p_site);
BEGIN
  IF NOT crm_private.web_can_run() THEN RAISE EXCEPTION 'Only Admin can change these settings' USING ERRCODE = 'PT403'; END IF;
  UPDATE public.site_agent_settings s SET
    enabled            = coalesce((p->>'enabled')::boolean, s.enabled),
    approval_mode      = coalesce(p->>'approval_mode', s.approval_mode),
    review_hours       = coalesce((p->>'review_hours')::int, s.review_hours),
    approver_id        = CASE WHEN p ? 'approver_id' THEN nullif(p->>'approver_id', '')::uuid ELSE s.approver_id END,
    new_posts_per_week = coalesce((p->>'new_posts_per_week')::int, s.new_posts_per_week),
    refreshes_per_week = coalesce((p->>'refreshes_per_week')::int, s.refreshes_per_week),
    languages          = CASE WHEN p ? 'languages' THEN ARRAY(SELECT jsonb_array_elements_text(p->'languages')) ELSE s.languages END,
    run_day            = coalesce(p->>'run_day', s.run_day),
    publish_time_ist   = coalesce((p->>'publish_time_ist')::time, s.publish_time_ist),
    topic_focus        = CASE WHEN p ? 'topic_focus' THEN p->>'topic_focus' ELSE s.topic_focus END,
    banned_topics      = CASE WHEN p ? 'banned_topics' THEN p->>'banned_topics' ELSE s.banned_topics END,
    house_rules        = CASE WHEN p ? 'house_rules' THEN p->>'house_rules' ELSE s.house_rules END,
    compliance_profile = coalesce(p->>'compliance_profile', s.compliance_profile),
    revalidate_url     = CASE WHEN p ? 'revalidate_url' THEN nullif(p->>'revalidate_url', '') ELSE s.revalidate_url END
  WHERE s.site_id = v;
  IF p ? 'languages' AND jsonb_array_length(p->'languages') = 0 THEN RAISE EXCEPTION 'Pick at least one language' USING ERRCODE = 'PT400'; END IF;
  RETURN public.api_blog_settings(v);
EXCEPTION WHEN check_violation THEN
  RAISE EXCEPTION 'Not saved: Legal Group (Bar Council profile) always needs a review step, and numbers must be in range' USING ERRCODE = 'PT400';
END $$;

-- Board: summaries only (no bodies), so the screen stays light.
CREATE OR REPLACE FUNCTION public.api_blog_board(p_site uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v uuid := crm_private.web_site_id(p_site);
BEGIN
  IF NOT crm_private.web_can_view() THEN RAISE EXCEPTION 'No access to Website' USING ERRCODE = 'PT403'; END IF;
  RETURN jsonb_build_object(
    'ideas', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'title', i.title, 'keyword', i.primary_keyword, 'intent', i.search_intent,
                'score', i.score, 'status', i.status, 'created_at', i.created_at) ORDER BY i.score DESC NULLS LAST, i.created_at DESC), '[]')
              FROM public.topic_ideas i WHERE i.site_id = v AND i.status IN ('new', 'chosen')),
    'posts', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'slug', b.slug, 'lang', b.lang, 'title', b.title, 'status', b.status,
                'keyword', b.primary_keyword, 'version', b.version, 'updated_at', b.updated_at, 'publish_at', b.publish_at,
                'review_deadline', b.review_deadline, 'is_online', EXISTS (SELECT 1 FROM public.blog_published x WHERE x.post_id = b.id),
                'failed', (SELECT count(*) FROM jsonb_array_elements(b.checks) c WHERE c->>'pass' = 'false')) ORDER BY b.updated_at DESC), '[]')
              FROM public.blog_posts b WHERE b.site_id = v AND b.status <> 'archived'),
    'is_approver', crm_private.blog_is_approver(v),
    'enabled', (SELECT s.enabled FROM public.site_agent_settings s WHERE s.site_id = v));
END $$;

CREATE OR REPLACE FUNCTION public.api_blog_post(p_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE b public.blog_posts; me uuid := crm_private.current_employee_id();
BEGIN
  IF NOT crm_private.web_can_view() THEN RAISE EXCEPTION 'No access to Website' USING ERRCODE = 'PT403'; END IF;
  SELECT * INTO b FROM public.blog_posts WHERE id = p_id;
  IF b.id IS NULL THEN RAISE EXCEPTION 'This post no longer exists' USING ERRCODE = 'PT404'; END IF;
  -- Opening the post is what unlocks Approve (no approving from the list without reading).
  IF b.status = 'awaiting_approval' AND crm_private.blog_is_approver(b.site_id) AND b.viewed_by_approver_at IS NULL THEN
    UPDATE public.blog_posts SET viewed_by_approver_at = now() WHERE id = b.id RETURNING * INTO b;
  END IF;
  RETURN to_jsonb(b) || jsonb_build_object(
    'reviewer_name', (SELECT r.name FROM public.web_reviewer r WHERE r.site_id = b.site_id AND r.slug = b.reviewer_slug),
    'approved_by_name', (SELECT e.name FROM public.employee e WHERE e.id = b.approved_by),
    'is_approver', crm_private.blog_is_approver(b.site_id),
    'online', (SELECT jsonb_build_object('version', x.version, 'published_at', x.published_at) FROM public.blog_published x WHERE x.post_id = b.id),
    'versions', (SELECT coalesce(jsonb_agg(jsonb_build_object('version', v.version, 'saved_at', v.saved_at, 'via', v.saved_via,
                  'by', (SELECT e.name FROM public.employee e WHERE e.id = v.saved_by)) ORDER BY v.version DESC), '[]')
                 FROM public.blog_post_versions v WHERE v.post_id = b.id),
    'me', me);
END $$;

CREATE OR REPLACE FUNCTION public.api_blog_post_version(p_id uuid, p_version int)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT crm_private.web_can_view() THEN RAISE EXCEPTION 'No access to Website' USING ERRCODE = 'PT403'; END IF;
  RETURN (SELECT to_jsonb(v) FROM public.blog_post_versions v WHERE v.post_id = p_id AND v.version = p_version);
END $$;

-- Staff edit. p_version guards against two people overwriting each other.
CREATE OR REPLACE FUNCTION public.api_blog_save(p_id uuid, p_version int, p jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE b public.blog_posts;
BEGIN
  IF NOT crm_private.web_can_run() THEN RAISE EXCEPTION 'Only Admin can edit posts' USING ERRCODE = 'PT403'; END IF;
  SELECT * INTO b FROM public.blog_posts WHERE id = p_id FOR UPDATE;
  IF b.id IS NULL THEN RAISE EXCEPTION 'This post no longer exists' USING ERRCODE = 'PT404'; END IF;
  IF b.version <> p_version THEN
    RAISE EXCEPTION 'Someone else saved this post a moment ago (now version %). Reopen it to see their changes.', b.version USING ERRCODE = 'PT409';
  END IF;
  PERFORM set_config('crm.blog_via', 'crm', true);
  UPDATE public.blog_posts SET
    title            = coalesce(p->>'title', title),
    meta_description = CASE WHEN p ? 'meta_description' THEN p->>'meta_description' ELSE meta_description END,
    h1               = CASE WHEN p ? 'h1' THEN p->>'h1' ELSE h1 END,
    body_md          = coalesce(p->>'body_md', body_md),
    faqs             = coalesce(p->'faqs', faqs),
    reviewer_slug    = CASE WHEN p ? 'reviewer_slug' THEN nullif(p->>'reviewer_slug', '') ELSE reviewer_slug END,
    status           = CASE WHEN status IN ('live', 'scheduled') THEN 'awaiting_approval' ELSE status END
  WHERE id = p_id;
  RETURN public.api_blog_post(p_id);
END $$;

-- Approve / reject (send back with what to change) / archive / restore.
CREATE OR REPLACE FUNCTION public.api_blog_decide(p_id uuid, p_action text, p_note text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE b public.blog_posts; me uuid := crm_private.current_employee_id();
BEGIN
  SELECT * INTO b FROM public.blog_posts WHERE id = p_id FOR UPDATE;
  IF b.id IS NULL THEN RAISE EXCEPTION 'This post no longer exists' USING ERRCODE = 'PT404'; END IF;
  IF me IS NULL OR NOT crm_private.blog_is_approver(b.site_id) THEN
    RAISE EXCEPTION 'Only the approver for this website or Admin can do this' USING ERRCODE = 'PT403';
  END IF;
  IF p_action = 'approve' THEN
    IF b.status <> 'awaiting_approval' THEN RAISE EXCEPTION 'This post is not waiting for approval' USING ERRCODE = 'PT409'; END IF;
    IF b.viewed_by_approver_at IS NULL THEN RAISE EXCEPTION 'Open the post and read it before approving' USING ERRCODE = 'PT409'; END IF;
    PERFORM set_config('crm.blog_approving', 'on', true);
    UPDATE public.blog_posts SET approved_by = me, approved_at = now(), approval_kind = 'manual',
      approved_hash = crm_private.blog_hash(b), status = 'scheduled', publish_at = coalesce(publish_at, now()), note = NULL
    WHERE id = p_id;
    PERFORM set_config('crm.blog_approving', 'off', true);
  ELSIF p_action = 'reject' THEN
    IF length(trim(coalesce(p_note, ''))) < 3 THEN RAISE EXCEPTION 'Write what should change' USING ERRCODE = 'PT400'; END IF;
    UPDATE public.blog_posts SET status = 'draft', note = p_note, review_deadline = NULL WHERE id = p_id;
  ELSIF p_action = 'archive' THEN
    UPDATE public.blog_posts SET status = 'archived' WHERE id = p_id;
    INSERT INTO public.blog_redirects (site_id, lang, from_slug, to_slug) VALUES (b.site_id, b.lang, b.slug, NULL)
      ON CONFLICT (site_id, lang, from_slug) DO UPDATE SET to_slug = NULL;
  ELSIF p_action = 'restore' THEN
    IF b.status <> 'archived' THEN RAISE EXCEPTION 'Only archived posts can be restored' USING ERRCODE = 'PT409'; END IF;
    UPDATE public.blog_posts SET status = CASE WHEN EXISTS (SELECT 1 FROM public.blog_published x WHERE x.post_id = b.id) THEN 'awaiting_approval' ELSE 'draft' END WHERE id = p_id;
    DELETE FROM public.blog_redirects WHERE site_id = b.site_id AND lang = b.lang AND from_slug = b.slug AND to_slug IS NULL;
  ELSE
    RAISE EXCEPTION 'Unknown action' USING ERRCODE = 'PT400';
  END IF;
  INSERT INTO public.audit_log (id, actor, action, entity, ts, payload)
  VALUES (gen_random_uuid(), me, 'blog.' || p_action, p_id::text, now(), jsonb_build_object('note', p_note, 'version', b.version));
  RETURN public.api_blog_post(p_id);
END $$;

CREATE OR REPLACE FUNCTION public.api_blog_idea(p_id uuid, p_status text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT crm_private.web_can_run() THEN RAISE EXCEPTION 'Only Admin can choose topics' USING ERRCODE = 'PT403'; END IF;
  IF p_status NOT IN ('new', 'chosen', 'rejected') THEN RAISE EXCEPTION 'Unknown choice' USING ERRCODE = 'PT400'; END IF;
  UPDATE public.topic_ideas SET status = p_status, updated_at = now() WHERE id = p_id;
  RETURN jsonb_build_object('ok', true);
END $$;

CREATE OR REPLACE FUNCTION public.api_blog_runs(p_site uuid, p_limit int DEFAULT 50)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v uuid := crm_private.web_site_id(p_site);
BEGIN
  IF NOT crm_private.web_can_view() THEN RAISE EXCEPTION 'No access to Website' USING ERRCODE = 'PT403'; END IF;
  RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'agent', coalesce(r.agent, r.job), 'status', r.status, 'summary', coalesce(r.summary, r.detail),
            'details', r.details, 'started_at', r.started_at, 'finished_at', r.finished_at) ORDER BY r.started_at DESC), '[]')
          FROM (SELECT * FROM public.web_run WHERE site_id = v AND agent IS NOT NULL ORDER BY started_at DESC LIMIT least(coalesce(p_limit, 50), 200)) r);
END $$;

-- Home card: posts waiting for a decision across all websites.
CREATE OR REPLACE FUNCTION public.api_blog_awaiting()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT crm_private.web_can_view() THEN RETURN '[]'::jsonb; END IF;
  RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'site_id', b.site_id, 'site', w.name, 'title', b.title, 'lang', b.lang,
            'review_deadline', b.review_deadline, 'mine', crm_private.blog_is_approver(b.site_id)) ORDER BY b.review_deadline NULLS LAST, b.updated_at), '[]')
          FROM public.blog_posts b JOIN public.web_site w ON w.id = b.site_id WHERE b.status = 'awaiting_approval');
END $$;

-- ---------------------------------------------------------------- agent RPCs (token-checked; called by the crm-blog-agent function)
CREATE OR REPLACE FUNCTION public.svc_blog_token_ok(p_token text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT coalesce(length(p_token) >= 32 AND p_token = (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'crm_blog_agent_token'), false)
$$;

-- Everything the agent needs to plan a site's week, without bodies of other posts.
CREATE OR REPLACE FUNCTION public.svc_blog_context(p_token text, p_site uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT public.svc_blog_token_ok(p_token) THEN RAISE EXCEPTION 'Bad agent token' USING ERRCODE = 'PT401'; END IF;
  RETURN (SELECT jsonb_build_object(
    'site', jsonb_build_object('id', w.id, 'name', w.name, 'url', w.url, 'brand_terms', w.brand_terms, 'key_pages', w.key_pages),
    'settings', to_jsonb(s) - 'revalidate_url' - 'approver_id' - 'updated_by',
    'reviewers', (SELECT coalesce(jsonb_agg(jsonb_build_object('slug', r.slug, 'name', r.name)), '[]') FROM public.web_reviewer r WHERE r.site_id = w.id),
    'posts', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'slug', b.slug, 'lang', b.lang, 'title', b.title, 'keyword', b.primary_keyword,
               'status', b.status, 'note', b.note, 'version', b.version, 'published_at', b.published_at)), '[]') FROM public.blog_posts b WHERE b.site_id = w.id),
    'ideas', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'title', i.title, 'keyword', i.primary_keyword, 'status', i.status, 'score', i.score)), '[]')
              FROM public.topic_ideas i WHERE i.site_id = w.id AND i.status IN ('new', 'chosen')),
    'site_pages', (SELECT coalesce(jsonb_agg(to_jsonb(pg) - 'site_id'), '[]') FROM (SELECT * FROM public.web_page wp WHERE wp.site_id = w.id LIMIT 500) pg))
  FROM public.web_site w JOIN public.site_agent_settings s ON s.site_id = w.id WHERE w.id = p_site);
END $$;

CREATE OR REPLACE FUNCTION public.svc_blog_sites(p_token text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT public.svc_blog_token_ok(p_token) THEN RAISE EXCEPTION 'Bad agent token' USING ERRCODE = 'PT401'; END IF;
  RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object('id', w.id, 'name', w.name, 'url', w.url, 'run_day', s.run_day,
            'new_posts_per_week', s.new_posts_per_week, 'refreshes_per_week', s.refreshes_per_week, 'languages', s.languages)), '[]')
          FROM public.web_site w JOIN public.site_agent_settings s ON s.site_id = w.id WHERE s.enabled);
END $$;

CREATE OR REPLACE FUNCTION public.svc_blog_idea_add(p_token text, p_site uuid, p jsonb)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v uuid;
BEGIN
  IF NOT public.svc_blog_token_ok(p_token) THEN RAISE EXCEPTION 'Bad agent token' USING ERRCODE = 'PT401'; END IF;
  INSERT INTO public.topic_ideas (site_id, title, primary_keyword, search_intent, evidence, score)
  VALUES (p_site, p->>'title', p->>'primary_keyword', p->>'search_intent', coalesce(p->'evidence', '{}'), (p->>'score')::int)
  ON CONFLICT (site_id, lower(primary_keyword)) WHERE primary_keyword IS NOT NULL AND status <> 'rejected' DO NOTHING
  RETURNING id INTO v;
  RETURN v;
END $$;

-- The agent saves a draft (new or a refresh of its own post) with its check results.
-- Status is decided here, never by the agent: failed checks -> checks_failed; site in 'auto' mode and all
-- checks passed -> scheduled; otherwise -> awaiting_approval (manual or timed review).
CREATE OR REPLACE FUNCTION public.svc_blog_submit(p_token text, p_site uuid, p jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  st public.site_agent_settings; b public.blog_posts; failed int; target text; pid uuid := nullif(p->>'id', '')::uuid;
BEGIN
  IF NOT public.svc_blog_token_ok(p_token) THEN RAISE EXCEPTION 'Bad agent token' USING ERRCODE = 'PT401'; END IF;
  SELECT * INTO st FROM public.site_agent_settings WHERE site_id = p_site;
  IF st.site_id IS NULL OR NOT st.enabled THEN RAISE EXCEPTION 'This website is switched OFF' USING ERRCODE = 'PT409'; END IF;
  IF p ? 'reviewer_slug' AND NOT EXISTS (SELECT 1 FROM public.web_reviewer r WHERE r.site_id = p_site AND r.slug = p->>'reviewer_slug') THEN
    RAISE EXCEPTION 'Unknown reviewer for this website' USING ERRCODE = 'PT400';
  END IF;
  failed := (SELECT count(*) FROM jsonb_array_elements(coalesce(p->'checks', '[]')) c WHERE coalesce(c->>'pass', 'false') <> 'true');
  IF jsonb_array_length(coalesce(p->'checks', '[]')) = 0 THEN failed := 1; END IF;
  target := CASE WHEN failed > 0 THEN 'checks_failed' WHEN st.approval_mode = 'auto' AND st.compliance_profile <> 'bci_rule36' THEN 'auto' ELSE 'awaiting_approval' END;
  PERFORM set_config('crm.blog_via', 'agent', true);

  IF pid IS NOT NULL THEN
    SELECT * INTO b FROM public.blog_posts WHERE id = pid AND site_id = p_site FOR UPDATE;
    IF b.id IS NULL THEN RAISE EXCEPTION 'Post not found for this website' USING ERRCODE = 'PT404'; END IF;
    IF b.status IN ('awaiting_approval', 'scheduled') THEN RAISE EXCEPTION 'This post is already waiting for a decision' USING ERRCODE = 'PT409'; END IF;
    UPDATE public.blog_posts SET title = p->>'title', meta_description = p->>'meta_description', h1 = p->>'h1', body_md = p->>'body_md',
      faqs = coalesce(p->'faqs', '[]'), sources = coalesce(p->'sources', '[]'), author_name = p->>'author_name',
      reviewer_slug = p->>'reviewer_slug', primary_keyword = p->>'primary_keyword', internal_links = coalesce(p->'internal_links', '[]'),
      schema_jsonld = p->'schema_jsonld', checks = coalesce(p->'checks', '[]'), note = NULL,
      status = CASE WHEN target = 'auto' THEN 'draft' ELSE target END
    WHERE id = pid RETURNING * INTO b;
  ELSE
    INSERT INTO public.blog_posts (site_id, idea_id, slug, lang, translation_of, title, meta_description, h1, body_md, faqs, sources,
      author_name, reviewer_slug, primary_keyword, internal_links, schema_jsonld, checks, status)
    VALUES (p_site, nullif(p->>'idea_id', '')::uuid, p->>'slug', coalesce(p->>'lang', 'en'), nullif(p->>'translation_of', '')::uuid,
      p->>'title', p->>'meta_description', p->>'h1', coalesce(p->>'body_md', ''), coalesce(p->'faqs', '[]'), coalesce(p->'sources', '[]'),
      p->>'author_name', p->>'reviewer_slug', p->>'primary_keyword', coalesce(p->'internal_links', '[]'), p->'schema_jsonld',
      coalesce(p->'checks', '[]'), CASE WHEN target = 'auto' THEN 'draft' ELSE target END)
    RETURNING * INTO b;
    UPDATE public.topic_ideas SET status = 'done', updated_at = now() WHERE id = b.idea_id;
  END IF;

  IF target = 'auto' THEN
    PERFORM set_config('crm.blog_approving', 'on', true);
    UPDATE public.blog_posts SET approval_kind = 'auto', approved_at = now(), approved_hash = crm_private.blog_hash(b),
      status = 'scheduled', publish_at = crm_private.blog_next_slot(p_site) WHERE id = b.id RETURNING * INTO b;
    PERFORM set_config('crm.blog_approving', 'off', true);
  END IF;
  RETURN jsonb_build_object('id', b.id, 'status', b.status, 'version', b.version, 'review_deadline', b.review_deadline, 'publish_at', b.publish_at);
EXCEPTION WHEN unique_violation THEN
  RAISE EXCEPTION 'A post with this slug already exists for this website and language' USING ERRCODE = 'PT409';
END $$;

CREATE OR REPLACE FUNCTION public.svc_blog_run(p_token text, p_site uuid, p jsonb)
RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v bigint;
BEGIN
  IF NOT public.svc_blog_token_ok(p_token) THEN RAISE EXCEPTION 'Bad agent token' USING ERRCODE = 'PT401'; END IF;
  IF p ? 'id' THEN
    UPDATE public.web_run SET status = coalesce(p->>'status', status), summary = coalesce(p->>'summary', summary),
      details = coalesce(p->'details', details), finished_at = CASE WHEN p->>'status' IN ('ok', 'error') THEN now() ELSE finished_at END
    WHERE id = (p->>'id')::bigint AND site_id = p_site RETURNING id INTO v;
  ELSE
    INSERT INTO public.web_run (job, status, detail, started_at, site_id, agent, summary, details, run_key)
    VALUES ('agent', 'running', p->>'summary', now(), p_site, p->>'agent', p->>'summary', p->'details', p->>'run_key')
    ON CONFLICT (run_key) WHERE run_key IS NOT NULL DO NOTHING RETURNING id INTO v;
    -- v is NULL when this run already exists: the caller must stop (no duplicate weekly runs).
  END IF;
  RETURN v;
END $$;

CREATE OR REPLACE FUNCTION public.svc_blog_report(p_token text, p_site uuid, p jsonb)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT public.svc_blog_token_ok(p_token) THEN RAISE EXCEPTION 'Bad agent token' USING ERRCODE = 'PT401'; END IF;
  INSERT INTO public.weekly_reports (site_id, week_start, traffic, leads, posts_published, wins, issues, next_actions)
  VALUES (p_site, (p->>'week_start')::date, coalesce(p->'traffic', '{}'), (p->>'leads')::int, (p->>'posts_published')::int,
          p->>'wins', p->>'issues', p->>'next_actions')
  ON CONFLICT (site_id, week_start) DO UPDATE SET traffic = EXCLUDED.traffic, leads = EXCLUDED.leads, posts_published = EXCLUDED.posts_published,
    wins = EXCLUDED.wins, issues = EXCLUDED.issues, next_actions = EXCLUDED.next_actions;
END $$;

-- ---------------------------------------------------------------- publishing
-- Next publish time for a site: today at its IST publish time if still ahead, otherwise tomorrow.
CREATE OR REPLACE FUNCTION crm_private.blog_next_slot(p_site uuid)
RETURNS timestamptz LANGUAGE sql STABLE SET search_path TO '' AS $$
  SELECT CASE WHEN t > now() THEN t ELSE t + interval '1 day' END
  FROM (SELECT ((now() AT TIME ZONE 'Asia/Kolkata')::date + s.publish_time_ist) AT TIME ZONE 'Asia/Kolkata' AS t
        FROM public.site_agent_settings s WHERE s.site_id = p_site) x
$$;

-- Runs every 15 minutes (pg_cron). 1) timed reviews past their deadline are approved by the timer;
-- 2) due scheduled posts become live (snapshot copied). Returns what went live so the publisher
-- function can refresh each website and ping IndexNow.
CREATE OR REPLACE FUNCTION crm_private.blog_tick()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE r public.blog_posts; out jsonb := '[]'::jsonb;
BEGIN
  PERFORM set_config('crm.blog_approving', 'on', true);
  FOR r IN SELECT b.* FROM public.blog_posts b JOIN public.site_agent_settings s ON s.site_id = b.site_id
           WHERE b.status = 'awaiting_approval' AND s.approval_mode = 'timed' AND b.review_deadline <= now() FOR UPDATE OF b LOOP
    UPDATE public.blog_posts SET approval_kind = 'timeout', approved_at = now(), approved_hash = crm_private.blog_hash(r),
      status = 'scheduled', publish_at = now() WHERE id = r.id;
  END LOOP;
  PERFORM set_config('crm.blog_approving', 'off', true);

  PERFORM set_config('crm.blog_publishing', 'on', true);
  FOR r IN SELECT b.* FROM public.blog_posts b JOIN public.site_agent_settings s ON s.site_id = b.site_id
           WHERE b.status = 'scheduled' AND b.publish_at <= now() AND b.approved_hash = crm_private.blog_hash(b)
             AND (b.translation_of IS NULL OR EXISTS (SELECT 1 FROM public.blog_published x WHERE x.post_id = b.translation_of))
           ORDER BY b.publish_at FOR UPDATE OF b LOOP
    INSERT INTO public.blog_published (post_id, site_id, slug, lang, translation_of, title, meta_description, h1, body_md, faqs, sources,
      author_name, reviewer_name, schema_jsonld, published_at, content_updated_at, version)
    VALUES (r.id, r.site_id, r.slug, r.lang, r.translation_of, r.title, r.meta_description, r.h1, r.body_md, r.faqs, r.sources, r.author_name,
      (SELECT w.name FROM public.web_reviewer w WHERE w.site_id = r.site_id AND w.slug = r.reviewer_slug), r.schema_jsonld,
      coalesce(r.published_at, now()), r.content_updated_at, r.version)
    ON CONFLICT (post_id) DO UPDATE SET slug = EXCLUDED.slug, title = EXCLUDED.title, meta_description = EXCLUDED.meta_description, h1 = EXCLUDED.h1,
      body_md = EXCLUDED.body_md, faqs = EXCLUDED.faqs, sources = EXCLUDED.sources, author_name = EXCLUDED.author_name,
      reviewer_name = EXCLUDED.reviewer_name, schema_jsonld = EXCLUDED.schema_jsonld, content_updated_at = EXCLUDED.content_updated_at,
      version = EXCLUDED.version;
    UPDATE public.blog_posts SET status = 'live', published_at = coalesce(published_at, now()) WHERE id = r.id;
    out := out || jsonb_build_object('post_id', r.id, 'site_id', r.site_id, 'slug', r.slug, 'lang', r.lang);
  END LOOP;
  PERFORM set_config('crm.blog_publishing', 'off', true);
  RETURN out;
END $$;

-- Called by the crm-blog-publisher function (cron token) so the website refresh + IndexNow happen after the DB step.
CREATE OR REPLACE FUNCTION public.svc_blog_tick(p_token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT coalesce(length(p_token) >= 32 AND p_token = (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'crm_cron_token'), false) THEN
    RAISE EXCEPTION 'Bad cron token' USING ERRCODE = 'PT401';
  END IF;
  RETURN jsonb_build_object('live', crm_private.blog_tick(),
    'sites', (SELECT coalesce(jsonb_object_agg(w.id, jsonb_build_object('url', w.url, 'revalidate_url', s.revalidate_url)), '{}')
              FROM public.web_site w JOIN public.site_agent_settings s ON s.site_id = w.id));
END $$;

REVOKE ALL ON FUNCTION crm_private.blog_tick() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.svc_blog_tick(text), public.svc_blog_context(text, uuid), public.svc_blog_sites(text),
  public.svc_blog_idea_add(text, uuid, jsonb), public.svc_blog_submit(text, uuid, jsonb), public.svc_blog_run(text, uuid, jsonb),
  public.svc_blog_report(text, uuid, jsonb), public.svc_blog_token_ok(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.svc_blog_tick(text), public.svc_blog_context(text, uuid), public.svc_blog_sites(text),
  public.svc_blog_idea_add(text, uuid, jsonb), public.svc_blog_submit(text, uuid, jsonb), public.svc_blog_run(text, uuid, jsonb),
  public.svc_blog_report(text, uuid, jsonb) TO service_role;
REVOKE ALL ON FUNCTION public.api_blog_settings(uuid), public.api_blog_settings_save(uuid, jsonb), public.api_blog_board(uuid),
  public.api_blog_post(uuid), public.api_blog_post_version(uuid, int), public.api_blog_save(uuid, int, jsonb),
  public.api_blog_decide(uuid, text, text), public.api_blog_idea(uuid, text), public.api_blog_runs(uuid, int), public.api_blog_awaiting() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.api_blog_settings(uuid), public.api_blog_settings_save(uuid, jsonb), public.api_blog_board(uuid),
  public.api_blog_post(uuid), public.api_blog_post_version(uuid, int), public.api_blog_save(uuid, int, jsonb),
  public.api_blog_decide(uuid, text, text), public.api_blog_idea(uuid, text), public.api_blog_runs(uuid, int), public.api_blog_awaiting() TO authenticated;

-- Agent token (created once; read it from Vault to put in the weekly routine).
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM vault.secrets WHERE name = 'crm_blog_agent_token') THEN
    PERFORM vault.create_secret(encode(extensions.gen_random_bytes(32), 'hex'), 'crm_blog_agent_token', 'Weekly website blog agent');
  END IF;
END $$;
