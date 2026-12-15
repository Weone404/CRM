-- Undo 173. Numbers switched to the main key keep using it (svc_wa_secrets falls back to it when a number has no key name).
DROP FUNCTION IF EXISTS public.svc_wa_number_use_shared(text);
DROP FUNCTION IF EXISTS public.svc_wa_key_problem(text, int, text);
