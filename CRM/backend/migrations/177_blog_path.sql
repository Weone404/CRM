-- 177 Per-site posts address (Book My Charter /insights, Legal Group /guides, others /blog),
-- and a guard so a new post can't take the address of a page the website already has.
-- Safe to run more than once.

ALTER TABLE public.site_agent_settings ADD COLUMN IF NOT EXISTS blog_path text NOT NULL DEFAULT '/blog';
ALTER TABLE public.site_agent_settings DROP CONSTRAINT IF EXISTS site_agent_settings_blog_path;
ALTER TABLE public.site_agent_settings ADD CONSTRAINT site_agent_settings_blog_path
  CHECK (blog_path ~ '^(/[a-z0-9]+(-[a-z0-9]+)*){1,3}$' AND length(blog_path) <= 40 AND blog_path !~ '^/hi(/|$)');
ALTER TABLE public.blog_posts ADD COLUMN IF NOT EXISTS replaces_page boolean NOT NULL DEFAULT false;

-- The address of one post on its website: English /<blog_path>/<slug>, Hindi /hi/<blog_path>/<slug>.
CREATE OR REPLACE FUNCTION crm_private.blog_path_of(p_site uuid, p_slug text, p_lang text)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT CASE WHEN p_lang = 'hi' THEN '/hi' ELSE '' END || coalesce((SELECT s.blog_path FROM public.site_agent_settings s WHERE s.site_id = p_site), '/blog') || '/' || p_slug
$$;
REVOKE ALL ON FUNCTION crm_private.blog_path_of(uuid, text, text) FROM PUBLIC, anon, authenticated;

-- Where each site keeps its articles today (from the live sitemaps).
UPDATE public.site_agent_settings s SET blog_path = '/insights'
  FROM public.web_site w WHERE w.id = s.site_id AND w.url ~* '^https://(www\.)?bookmycharter\.in' AND s.blog_path = '/blog';
UPDATE public.site_agent_settings s SET blog_path = '/guides'
  FROM public.web_site w WHERE w.id = s.site_id AND w.url ~* '^https://(www\.)?legalgroup\.in' AND s.blog_path = '/blog';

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
    revalidate_url     = CASE WHEN p ? 'revalidate_url' THEN nullif(p->>'revalidate_url', '') ELSE s.revalidate_url END,
    blog_path          = CASE WHEN p ? 'blog_path' THEN coalesce(lower(rtrim(nullif(btrim(p->>'blog_path'), ''), '/')), s.blog_path) ELSE s.blog_path END
  WHERE s.site_id = v;
  IF p ? 'languages' AND jsonb_array_length(p->'languages') = 0 THEN RAISE EXCEPTION 'Pick at least one language' USING ERRCODE = 'PT400'; END IF;
  RETURN public.api_blog_settings(v);
EXCEPTION WHEN check_violation THEN
  RAISE EXCEPTION 'Not saved: Legal Group (Bar Council profile) always needs a review step, numbers must be in range, and the posts address must look like /insights' USING ERRCODE = 'PT400';
END $$;

CREATE OR REPLACE FUNCTION public.svc_blog_submit(p_token text, p_site uuid, p jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  st public.site_agent_settings; b public.blog_posts; failed int; target text; pid uuid := nullif(p->>'id', '')::uuid; rep boolean; taken boolean;
BEGIN
  IF NOT public.svc_blog_token_ok(p_token) THEN RAISE EXCEPTION 'Bad agent token' USING ERRCODE = 'PT401'; END IF;
  SELECT * INTO st FROM public.site_agent_settings WHERE site_id = p_site;
  IF st.site_id IS NULL OR NOT st.enabled THEN RAISE EXCEPTION 'This website is switched OFF' USING ERRCODE = 'PT409'; END IF;
  IF p ? 'reviewer_slug' AND NOT EXISTS (SELECT 1 FROM public.web_reviewer r WHERE r.site_id = p_site AND r.slug = p->>'reviewer_slug') THEN
    RAISE EXCEPTION 'Unknown reviewer for this website' USING ERRCODE = 'PT400';
  END IF;
  failed := (SELECT count(*) FROM jsonb_array_elements(coalesce(p->'checks', '[]')) c WHERE coalesce(c->>'pass', 'false') <> 'true');
  IF jsonb_array_length(coalesce(p->'checks', '[]')) = 0 THEN failed := 1; END IF;
  -- A new post may not take the address of a page the website already has, unless the agent says it replaces that page.
  -- A post that replaces an existing page is never auto-published: a person always approves it.
  IF pid IS NULL THEN
    rep := coalesce((p->>'replaces_page')::boolean, false);
    taken := EXISTS (SELECT 1 FROM public.web_page wp WHERE wp.site_id = p_site
               AND rtrim(regexp_replace(wp.url, '^https?://[^/]+', ''), '/') = crm_private.blog_path_of(p_site, p->>'slug', coalesce(p->>'lang', 'en')));
    IF taken AND NOT rep THEN
      RAISE EXCEPTION 'The website already has a page at %; send replaces_page=true to rewrite it', crm_private.blog_path_of(p_site, p->>'slug', coalesce(p->>'lang', 'en')) USING ERRCODE = 'PT409';
    END IF;
    rep := rep AND taken;
  ELSE
    rep := coalesce((SELECT x.replaces_page FROM public.blog_posts x WHERE x.id = pid), false);
  END IF;
  target := CASE WHEN failed > 0 THEN 'checks_failed' WHEN st.approval_mode = 'auto' AND st.compliance_profile <> 'bci_rule36' AND NOT rep THEN 'auto' ELSE 'awaiting_approval' END;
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
      author_name, reviewer_slug, primary_keyword, internal_links, schema_jsonld, checks, replaces_page, status)
    VALUES (p_site, nullif(p->>'idea_id', '')::uuid, p->>'slug', coalesce(p->>'lang', 'en'), nullif(p->>'translation_of', '')::uuid,
      p->>'title', p->>'meta_description', p->>'h1', coalesce(p->>'body_md', ''), coalesce(p->'faqs', '[]'), coalesce(p->'sources', '[]'),
      p->>'author_name', p->>'reviewer_slug', p->>'primary_keyword', coalesce(p->'internal_links', '[]'), p->'schema_jsonld',
      coalesce(p->'checks', '[]'), rep, CASE WHEN target = 'auto' THEN 'draft' ELSE target END)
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

CREATE OR REPLACE FUNCTION public.svc_blog_tick(p_token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT crm_private.blog_cron_ok(p_token) THEN RAISE EXCEPTION 'Bad cron token' USING ERRCODE = 'PT401'; END IF;
  RETURN jsonb_build_object('live', crm_private.blog_tick(),
    'sites', (SELECT coalesce(jsonb_object_agg(w.id, jsonb_build_object('name', w.name, 'url', w.url, 'revalidate_url', s.revalidate_url, 'blog_path', s.blog_path)), '{}')
              FROM public.web_site w JOIN public.site_agent_settings s ON s.site_id = w.id),
    'revalidate_secret', (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'crm_blog_revalidate_secret'),
    'indexnow_key', (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'crm_indexnow_key'));
END $$;

-- The post sheet shows the real address on the website.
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
    'path', crm_private.blog_path_of(b.site_id, b.slug, b.lang),
    'site_url', (SELECT w.url FROM public.web_site w WHERE w.id = b.site_id),
    'me', me);
END $$;
