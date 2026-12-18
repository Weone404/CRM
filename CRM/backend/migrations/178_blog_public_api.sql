-- 178 Public read API for the websites' blog pages (called with the publishable key, like pub_web_reviews).
-- The site is found by its host name, so each website only ever sees its own live posts.
-- pair_slug links an English post and its Hindi version in both directions (for hreflang and the language switch).
-- Safe to run more than once.

CREATE OR REPLACE FUNCTION crm_private.blog_site_by_host(p_host text)
RETURNS uuid LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT s.id FROM public.web_site s
  WHERE regexp_replace(lower(split_part(regexp_replace(coalesce(s.url, ''), '^https?://', ''), '/', 1)), '^www\.', '')
      = regexp_replace(lower(coalesce(p_host, '')), '^www\.', '')
  LIMIT 1
$$;
REVOKE ALL ON FUNCTION crm_private.blog_site_by_host(text) FROM PUBLIC, anon, authenticated;

-- Every live post of one website: the list for the index page and the sitemap (no bodies).
CREATE OR REPLACE FUNCTION public.pub_blog_list(p_host text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  WITH s AS (SELECT crm_private.blog_site_by_host(p_host) AS id),
  live AS (
    SELECT p.*, b.reviewer_slug FROM public.blog_published p JOIN public.blog_posts b ON b.id = p.post_id AND b.status <> 'archived'
    WHERE p.site_id = (SELECT id FROM s))
  SELECT coalesce(jsonb_agg(jsonb_build_object(
      'slug', l.slug, 'lang', l.lang, 'title', l.title, 'description', l.meta_description,
      'published_at', l.published_at, 'updated_at', l.content_updated_at, 'reviewer_slug', l.reviewer_slug,
      'pair_slug', coalesce((SELECT t.slug FROM live t WHERE t.post_id = l.translation_of),
                            (SELECT t.slug FROM live t WHERE t.translation_of = l.post_id LIMIT 1)))
    ORDER BY l.published_at DESC), '[]')
  FROM live l
$$;

-- One live post in full, or the slug it now redirects to.
CREATE OR REPLACE FUNCTION public.pub_blog_post(p_host text, p_slug text, p_lang text DEFAULT 'en')
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  WITH s AS (SELECT crm_private.blog_site_by_host(p_host) AS id),
  live AS (
    SELECT p.* FROM public.blog_published p JOIN public.blog_posts b ON b.id = p.post_id AND b.status <> 'archived'
    WHERE p.site_id = (SELECT id FROM s))
  SELECT coalesce(
    (SELECT jsonb_build_object('slug', l.slug, 'lang', l.lang, 'title', l.title, 'description', l.meta_description, 'h1', l.h1,
        'body_md', l.body_md, 'faqs', l.faqs, 'sources', l.sources, 'author_name', l.author_name, 'reviewer_name', l.reviewer_name,
        'reviewer_slug', (SELECT b.reviewer_slug FROM public.blog_posts b WHERE b.id = l.post_id),
        'published_at', l.published_at, 'updated_at', l.content_updated_at,
        'pair_slug', coalesce((SELECT t.slug FROM live t WHERE t.post_id = l.translation_of),
                              (SELECT t.slug FROM live t WHERE t.translation_of = l.post_id LIMIT 1)))
     FROM live l WHERE l.slug = p_slug AND l.lang = coalesce(p_lang, 'en')),
    (SELECT jsonb_build_object('redirect', r.to_slug) FROM public.blog_redirects r
     WHERE r.site_id = (SELECT id FROM s) AND r.lang = coalesce(p_lang, 'en') AND r.from_slug = p_slug LIMIT 1))
$$;

REVOKE ALL ON FUNCTION public.pub_blog_list(text), public.pub_blog_post(text, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.pub_blog_list(text), public.pub_blog_post(text, text, text) TO anon, authenticated, service_role;
