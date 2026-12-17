-- Undo 175 Site agents. Removes the blog agent tables, views, functions and triggers.
-- Posts are deleted with it: export blog_posts first if any are live.
DROP TRIGGER IF EXISTS web_site_agent_row ON public.web_site;
DROP VIEW IF EXISTS public.blog_public;
DROP VIEW IF EXISTS public.blog_public_redirects;
DROP FUNCTION IF EXISTS public.svc_blog_tick(text);
DROP FUNCTION IF EXISTS public.svc_blog_report(text, uuid, jsonb);
DROP FUNCTION IF EXISTS public.svc_blog_run(text, uuid, jsonb);
DROP FUNCTION IF EXISTS public.svc_blog_submit(text, uuid, jsonb);
DROP FUNCTION IF EXISTS public.svc_blog_idea_add(text, uuid, jsonb);
DROP FUNCTION IF EXISTS public.svc_blog_sites(text);
DROP FUNCTION IF EXISTS public.svc_blog_context(text, uuid);
DROP FUNCTION IF EXISTS public.svc_blog_token_ok(text);
DROP FUNCTION IF EXISTS public.api_blog_awaiting();
DROP FUNCTION IF EXISTS public.api_blog_runs(uuid, int);
DROP FUNCTION IF EXISTS public.api_blog_idea(uuid, text);
DROP FUNCTION IF EXISTS public.api_blog_decide(uuid, text, text);
DROP FUNCTION IF EXISTS public.api_blog_save(uuid, int, jsonb);
DROP FUNCTION IF EXISTS public.api_blog_post_version(uuid, int);
DROP FUNCTION IF EXISTS public.api_blog_post(uuid);
DROP FUNCTION IF EXISTS public.api_blog_board(uuid);
DROP FUNCTION IF EXISTS public.api_blog_settings_save(uuid, jsonb);
DROP FUNCTION IF EXISTS public.api_blog_settings(uuid);
DROP TABLE IF EXISTS public.weekly_reports, public.blog_redirects, public.blog_post_versions, public.blog_published, public.blog_posts,
  public.topic_ideas, public.site_agent_settings CASCADE;
DROP FUNCTION IF EXISTS crm_private.blog_tick();
DROP FUNCTION IF EXISTS crm_private.blog_next_slot(uuid);
DROP FUNCTION IF EXISTS crm_private.web_site_agent_row();
DROP FUNCTION IF EXISTS crm_private.site_agent_settings_guard();
DROP FUNCTION IF EXISTS crm_private.blog_posts_version();
DROP FUNCTION IF EXISTS crm_private.blog_posts_guard();
DROP FUNCTION IF EXISTS crm_private.blog_is_approver(uuid);
DROP FUNCTION IF EXISTS crm_private.blog_hash(public.blog_posts);
DROP INDEX IF EXISTS public.web_run_run_key;
ALTER TABLE public.web_run DROP COLUMN IF EXISTS run_key, DROP COLUMN IF EXISTS details, DROP COLUMN IF EXISTS summary, DROP COLUMN IF EXISTS agent;
-- The Vault secret crm_blog_agent_token is left in place (delete it in Vault if no longer needed).
