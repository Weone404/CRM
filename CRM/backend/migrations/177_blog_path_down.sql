-- Undo 177 (functions: re-run 175 and 176 to restore their previous bodies).
ALTER TABLE public.site_agent_settings DROP CONSTRAINT IF EXISTS site_agent_settings_blog_path;
ALTER TABLE public.site_agent_settings DROP COLUMN IF EXISTS blog_path;
ALTER TABLE public.blog_posts DROP COLUMN IF EXISTS replaces_page;
DROP FUNCTION IF EXISTS crm_private.blog_path_of(uuid, text, text);
