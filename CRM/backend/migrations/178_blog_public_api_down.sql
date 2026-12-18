-- Undo 178: the websites' read API for CRM blog posts.
DROP FUNCTION IF EXISTS public.pub_blog_post(text, text, text);
DROP FUNCTION IF EXISTS public.pub_blog_list(text);
DROP FUNCTION IF EXISTS crm_private.blog_site_by_host(text);
