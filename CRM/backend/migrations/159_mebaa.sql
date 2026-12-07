-- 159: MEBAA (sidebar > Growth > MEBAA). We One Aviation's MEBAA Show 2026 outreach desk: 128 international aviation
-- companies, their India Entry Desk emails, follow-ups, replies, show meetings (8-10 Dec 2026, DWC Dubai) and notes.
--
--   159b_mebaa_seed.sql      the 128 companies with their own email (may already have run on production)
--   browser                  only api_mebaa_* (signed-in staff, Admin + people Admin grants, like Fleet)
--   crm-mebaa Edge Function  only svc_mebaa_*: sends through the MEBAA HIOX mailbox (SMTP 465), copies the email to its
--                            Sent folder, reads replies (IMAP, never marks anything as read)
--   No cron, no timers: everything happens when someone presses a button.
--
-- Nothing in Leads, Academy, ADS, Amazon, WhatsApp, Fleet or FlightBridge is changed. The Vault page gets a MEBAA entry by
-- wrapping api_vault_overview (the same way 116 did); 159_mebaa_down.sql puts the previous version back.
-- Re-runnable, and safe whether or not 159b ran first. Never drops or overwrites data.

-- =====================================================================================================================
-- 1. Tables
-- =====================================================================================================================
CREATE TABLE IF NOT EXISTS public.mebaa_companies (
  id bigserial PRIMARY KEY,
  list_no int UNIQUE NOT NULL,
  company text NOT NULL,
  category text, tier text, priority text,
  contact_name text, contact_email text, contact_phone text, stand text,
  stage text NOT NULL DEFAULT 'to_email',
  subject text, body text,
  first_sent_at timestamptz,
  followup1_due date, followup1_sent_at timestamptz,
  followup2_due date, followup2_sent_at timestamptz,
  next_step text, note text,
  updated_at timestamptz NOT NULL DEFAULT now(),
  created_at timestamptz NOT NULL DEFAULT now());
ALTER TABLE public.mebaa_companies ADD COLUMN IF NOT EXISTS do_not_contact boolean NOT NULL DEFAULT false;
ALTER TABLE public.mebaa_companies ADD COLUMN IF NOT EXISTS dnc_suggested boolean NOT NULL DEFAULT false;   -- a reply that looks like "no"
ALTER TABLE public.mebaa_companies ADD COLUMN IF NOT EXISTS last_reply_at timestamptz;
ALTER TABLE public.mebaa_companies ADD COLUMN IF NOT EXISTS first_message_id text;                           -- follow-ups reply to it
ALTER TABLE public.mebaa_companies ADD COLUMN IF NOT EXISTS owner_id uuid;
ALTER TABLE public.mebaa_companies DROP CONSTRAINT IF EXISTS mebaa_companies_stage_check;
ALTER TABLE public.mebaa_companies ADD CONSTRAINT mebaa_companies_stage_check
  CHECK (stage IN ('to_email', 'emailed', 'replied', 'meeting', 'proposal', 'signed', 'not_interested'));

CREATE TABLE IF NOT EXISTS public.mebaa_meetings (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id bigint REFERENCES public.mebaa_companies(id) ON DELETE CASCADE,
  meet_date date NOT NULL,                                -- Dubai local date (Asia/Dubai)
  start_time time NOT NULL,                               -- Dubai local time
  duration_min int NOT NULL DEFAULT 20,
  location text,
  status text NOT NULL DEFAULT 'planned',
  notes text,
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now());
ALTER TABLE public.mebaa_meetings DROP CONSTRAINT IF EXISTS mebaa_meetings_meet_date_check;          -- dates are free (calls after the show)
ALTER TABLE public.mebaa_meetings DROP CONSTRAINT IF EXISTS mebaa_meetings_status_check;
ALTER TABLE public.mebaa_meetings ADD CONSTRAINT mebaa_meetings_status_check CHECK (status IN ('planned', 'done', 'missed', 'cancelled'));
ALTER TABLE public.mebaa_meetings DROP CONSTRAINT IF EXISTS mebaa_meetings_duration_check;
ALTER TABLE public.mebaa_meetings ADD CONSTRAINT mebaa_meetings_duration_check CHECK (duration_min BETWEEN 5 AND 240);
ALTER TABLE public.mebaa_meetings ADD COLUMN IF NOT EXISTS updated_at timestamptz NOT NULL DEFAULT now();

CREATE TABLE IF NOT EXISTS public.mebaa_notes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id bigint REFERENCES public.mebaa_companies(id) ON DELETE CASCADE,
  body text NOT NULL,
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now());

CREATE TABLE IF NOT EXISTS public.mebaa_email_log (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id bigint REFERENCES public.mebaa_companies(id) ON DELETE CASCADE,
  kind text NOT NULL,
  to_email text NOT NULL,
  subject text NOT NULL,
  gmail_message_id text,                                  -- from 159b, unused
  status text NOT NULL DEFAULT 'sent',
  error text,
  sent_at timestamptz NOT NULL DEFAULT now());
ALTER TABLE public.mebaa_email_log ADD COLUMN IF NOT EXISTS message_id text;
ALTER TABLE public.mebaa_email_log ADD COLUMN IF NOT EXISTS claimed_at timestamptz;
ALTER TABLE public.mebaa_email_log ADD COLUMN IF NOT EXISTS warning text;                             -- e.g. "not copied to Sent"
ALTER TABLE public.mebaa_email_log ADD COLUMN IF NOT EXISTS sent_by uuid;
ALTER TABLE public.mebaa_email_log DROP CONSTRAINT IF EXISTS mebaa_email_log_status_check;
ALTER TABLE public.mebaa_email_log ADD CONSTRAINT mebaa_email_log_status_check CHECK (status IN ('sending', 'sent', 'failed'));
ALTER TABLE public.mebaa_email_log DROP CONSTRAINT IF EXISTS mebaa_email_log_kind_check;
ALTER TABLE public.mebaa_email_log ADD CONSTRAINT mebaa_email_log_kind_check CHECK (kind IN ('first', 'followup1', 'followup2', 'manual'));
-- The same email can never go twice (a double tap, two people, two tabs).
CREATE UNIQUE INDEX IF NOT EXISTS mebaa_email_log_once ON public.mebaa_email_log (company_id, kind)
  WHERE status IN ('sending', 'sent') AND kind <> 'manual';
CREATE INDEX IF NOT EXISTS mebaa_email_log_recent ON public.mebaa_email_log (sent_at) WHERE status IN ('sending', 'sent');
CREATE INDEX IF NOT EXISTS mebaa_meetings_day ON public.mebaa_meetings (meet_date, start_time);
CREATE INDEX IF NOT EXISTS mebaa_notes_company ON public.mebaa_notes (company_id, created_at);

CREATE TABLE IF NOT EXISTS public.mebaa_access (
  employee_id uuid PRIMARY KEY REFERENCES public.employee(id) ON DELETE CASCADE,
  can_manage boolean NOT NULL DEFAULT false,               -- send emails, edit email texts, settings, import
  added_by uuid, created_at timestamptz NOT NULL DEFAULT now());

CREATE TABLE IF NOT EXISTS public.mebaa_settings (
  key text PRIMARY KEY,
  value jsonb NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT now(),
  updated_by uuid);

INSERT INTO public.mebaa_settings (key, value) VALUES
  ('sender', '{"host": "host2.dnsinweb.com", "port": 465, "username": "", "from_name": "Capt. Nitin Rana – We One Aviation", "reply_to": "", "sent_folder": ""}'),
  ('append_to_sent', 'true'),
  ('throttle_seconds', '5'),
  ('max_per_hour', '40'),
  ('signature', to_jsonb(E'Warm regards,\n\nCapt. Nitin Rana\nFounder & Director\nWE ONE AVIATION | India\n\nAME – DGCA | FAA | EASA\nPilot – DGCA | FAA\n\nMobile / WhatsApp: +91 70426 66674\nIndia'::text)),
  ('followup1_subject', to_jsonb('Re: {subject}'::text)),
  ('followup1_body', to_jsonb(E'Dear {company} Team,\n\nFollowing up on my note about supporting {company}''s growth in India through our India Entry Desk: market entry, company setup and paperwork, DGCA approvals and an on-ground team.\n\nIf useful, I can share a short proposal tailored to your business, or we can set up a 20-minute video call at a time that suits you.\n\nIf this isn''t relevant for you, just reply "no thanks" and I won''t write again.\n\n{signature}'::text)),
  ('followup2_subject', to_jsonb('Re: {subject}'::text)),
  ('followup2_body', to_jsonb(E'Dear {company} Team,\n\nA short final note from my side. If expanding or supporting your business in India is in your plans for 2027, we would be glad to help with setup, approvals and on-ground support. Just reply to this email or message me on WhatsApp at +91 70426 66674.\n\n{signature}'::text))
ON CONFLICT (key) DO NOTHING;

-- Locked down: the browser only uses the api_mebaa_* functions below, the Edge Function the svc_mebaa_* ones.
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['mebaa_companies', 'mebaa_meetings', 'mebaa_notes', 'mebaa_email_log', 'mebaa_access', 'mebaa_settings'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM anon, authenticated', t);
    EXECUTE format('GRANT ALL ON public.%I TO service_role', t);
  END LOOP;
END $$;
REVOKE ALL ON SEQUENCE public.mebaa_companies_id_seq FROM anon, authenticated;
GRANT USAGE, SELECT ON SEQUENCE public.mebaa_companies_id_seq TO service_role;

-- =====================================================================================================================
-- 2. Helpers
-- =====================================================================================================================
CREATE OR REPLACE FUNCTION crm_private.mebaa_can_view() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT crm_private.is_admin() OR EXISTS (SELECT 1 FROM public.mebaa_access a WHERE a.employee_id = crm_private.current_employee_id())
$$;
CREATE OR REPLACE FUNCTION crm_private.mebaa_can_manage() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT crm_private.is_admin() OR EXISTS (SELECT 1 FROM public.mebaa_access a WHERE a.employee_id = crm_private.current_employee_id() AND a.can_manage)
$$;
CREATE OR REPLACE FUNCTION crm_private.mebaa_require(p_manage boolean DEFAULT false) RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NOT crm_private.mebaa_can_view() THEN
    RAISE EXCEPTION 'You do not have access to MEBAA' USING ERRCODE = 'PT403';
  END IF;
  IF p_manage AND NOT crm_private.mebaa_can_manage() THEN
    RAISE EXCEPTION 'You do not have permission to send emails or change MEBAA settings' USING ERRCODE = 'PT403';
  END IF;
END $$;

CREATE OR REPLACE FUNCTION crm_private.mebaa_today_ist() RETURNS date
LANGUAGE sql STABLE SET search_path = '' AS $$ SELECT (now() AT TIME ZONE 'Asia/Kolkata')::date $$;

-- Pipeline order; 'not_interested' sits outside it (0) and is never set automatically.
CREATE OR REPLACE FUNCTION crm_private.mebaa_stage_rank(p text) RETURNS int
LANGUAGE sql IMMUTABLE SET search_path = '' AS $$
  SELECT CASE p WHEN 'to_email' THEN 1 WHEN 'emailed' THEN 2 WHEN 'replied' THEN 3 WHEN 'meeting' THEN 4
                WHEN 'proposal' THEN 5 WHEN 'signed' THEN 6 ELSE 0 END
$$;
-- The stage after an automatic event: only ever forward, never out of 'not_interested'.
CREATE OR REPLACE FUNCTION crm_private.mebaa_forward(p_now text, p_to text) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = '' AS $$
  SELECT CASE WHEN p_now = 'not_interested' THEN p_now
              WHEN crm_private.mebaa_stage_rank(p_to) > crm_private.mebaa_stage_rank(p_now) THEN p_to ELSE p_now END
$$;

CREATE OR REPLACE FUNCTION crm_private.mebaa_clean_email(p text) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = '' AS $$
DECLARE e text := lower(trim(coalesce(p, '')));
BEGIN
  IF e = '' THEN RETURN NULL; END IF;
  IF e !~ '^[a-z0-9._%+''-]+@[a-z0-9-]+(\.[a-z0-9-]+)*\.[a-z]{2,}$' THEN
    RAISE EXCEPTION 'That email address does not look right: %', p USING ERRCODE = 'PT422';
  END IF;
  RETURN e;
END $$;

CREATE OR REPLACE FUNCTION crm_private.mebaa_setting(p_key text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$ SELECT value FROM public.mebaa_settings WHERE key = p_key $$;

-- Saved? last 4 and date of the MEBAA mailbox password (never the password itself).
CREATE OR REPLACE FUNCTION crm_private.mebaa_secret_meta() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT coalesce((SELECT jsonb_build_object('set', true, 'last4', right(d.decrypted_secret, 4), 'updated_at', d.updated_at)
                     FROM vault.decrypted_secrets d WHERE d.name = 'crm_mebaa_smtp_password' LIMIT 1), jsonb_build_object('set', false))
$$;

CREATE OR REPLACE FUNCTION crm_private.mebaa_touch() RETURNS trigger
LANGUAGE plpgsql SET search_path = '' AS $$ BEGIN NEW.updated_at := now(); RETURN NEW; END $$;
DROP TRIGGER IF EXISTS mebaa_companies_touch ON public.mebaa_companies;
CREATE TRIGGER mebaa_companies_touch BEFORE UPDATE ON public.mebaa_companies FOR EACH ROW EXECUTE FUNCTION crm_private.mebaa_touch();
DROP TRIGGER IF EXISTS mebaa_meetings_touch ON public.mebaa_meetings;
CREATE TRIGGER mebaa_meetings_touch BEFORE UPDATE ON public.mebaa_meetings FOR EACH ROW EXECUTE FUNCTION crm_private.mebaa_touch();

-- A sending row older than 10 minutes was interrupted (function crashed, phone lost signal): release it.
CREATE OR REPLACE FUNCTION crm_private.mebaa_release_stale() RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
  UPDATE public.mebaa_email_log SET status = 'failed', error = 'interrupted'
   WHERE status = 'sending' AND coalesce(claimed_at, sent_at) < now() - interval '10 minutes'
$$;

-- One company row as the screen shows it (no email body: that comes with the company sheet).
CREATE OR REPLACE FUNCTION crm_private.mebaa_row(c public.mebaa_companies) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT jsonb_build_object('id', c.id, 'list_no', c.list_no, 'company', c.company, 'category', c.category, 'tier', c.tier,
    'priority', c.priority, 'contact_name', c.contact_name, 'contact_email', c.contact_email, 'contact_phone', c.contact_phone,
    'stand', c.stand, 'stage', c.stage, 'next_step', c.next_step, 'subject', c.subject, 'note', c.note,
    'first_sent_at', c.first_sent_at, 'followup1_due', c.followup1_due, 'followup1_sent_at', c.followup1_sent_at,
    'followup2_due', c.followup2_due, 'followup2_sent_at', c.followup2_sent_at, 'do_not_contact', c.do_not_contact,
    'dnc_suggested', c.dnc_suggested, 'last_reply_at', c.last_reply_at, 'updated_at', c.updated_at)
$$;

-- =====================================================================================================================
-- 3. CRM functions (signed-in staff)
-- =====================================================================================================================
CREATE OR REPLACE FUNCTION public.api_mebaa_access() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT jsonb_build_object('can_view', crm_private.mebaa_can_view(), 'can_manage', crm_private.mebaa_can_manage(),
    'is_admin', crm_private.is_admin(), 'employee_id', crm_private.current_employee_id())
$$;

CREATE OR REPLACE FUNCTION public.api_mebaa_access_list() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NOT crm_private.is_admin() THEN RAISE EXCEPTION 'Only Admin can change who has access' USING ERRCODE = 'PT403'; END IF;
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id', e.id, 'name', e.name, 'department', e.department,
           'has_access', a.employee_id IS NOT NULL, 'can_manage', coalesce(a.can_manage, false)) ORDER BY a.employee_id IS NULL, e.name)
    FROM public.employee e LEFT JOIN public.mebaa_access a ON a.employee_id = e.id
   WHERE e.active AND coalesce(e.department, '') <> 'Admin'), '[]');
END $$;

CREATE OR REPLACE FUNCTION public.api_mebaa_access_set(p_employee uuid, p_on boolean, p_manage boolean DEFAULT false) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NOT crm_private.is_admin() THEN RAISE EXCEPTION 'Only Admin can change who has access' USING ERRCODE = 'PT403'; END IF;
  IF p_on THEN
    INSERT INTO public.mebaa_access (employee_id, can_manage, added_by) VALUES (p_employee, coalesce(p_manage, false), crm_private.current_employee_id())
    ON CONFLICT (employee_id) DO UPDATE SET can_manage = EXCLUDED.can_manage;
  ELSE
    DELETE FROM public.mebaa_access WHERE employee_id = p_employee;
  END IF;
END $$;

-- Everything the MEBAA screen needs in one call.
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
    'access', public.api_mebaa_access(),
    'at', now());
END $$;

-- One company with its email text, history, notes and meetings.
CREATE OR REPLACE FUNCTION public.api_mebaa_company(p_id bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE c public.mebaa_companies;
BEGIN
  PERFORM crm_private.mebaa_require();
  SELECT * INTO c FROM public.mebaa_companies WHERE id = p_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Company not found' USING ERRCODE = 'PT404'; END IF;
  RETURN crm_private.mebaa_row(c) || jsonb_build_object('body', c.body,
    'emails', coalesce((SELECT jsonb_agg(jsonb_build_object('id', l.id, 'kind', l.kind, 'to', l.to_email, 'subject', l.subject,
        'status', l.status, 'error', l.error, 'warning', l.warning, 'sent_at', l.sent_at, 'by', e.name) ORDER BY l.sent_at DESC)
      FROM public.mebaa_email_log l LEFT JOIN public.employee e ON e.id = l.sent_by WHERE l.company_id = p_id), '[]'),
    'notes', coalesce((SELECT jsonb_agg(jsonb_build_object('id', n.id, 'body', n.body, 'at', n.created_at, 'by', e.name) ORDER BY n.created_at DESC)
      FROM public.mebaa_notes n LEFT JOIN public.employee e ON e.id = n.created_by WHERE n.company_id = p_id), '[]'),
    'meetings', coalesce((SELECT jsonb_agg(jsonb_build_object('id', m.id, 'meet_date', m.meet_date, 'start_time', to_char(m.start_time, 'HH24:MI'),
        'duration_min', m.duration_min, 'location', m.location, 'status', m.status, 'notes', m.notes) ORDER BY m.meet_date, m.start_time)
      FROM public.mebaa_meetings m WHERE m.company_id = p_id), '[]'));
END $$;

-- Edit a company. Anyone with access: contact, stand, stage, next step, note, do-not-contact. Manage only: email text, owner.
-- p_expected: the updated_at the screen saw; if someone changed the company since, nothing is saved (PT409).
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
                 'dnc_suggested', 'subject', 'body', 'owner_id') THEN
      RAISE EXCEPTION 'Unknown field %', k USING ERRCODE = 'PT422';
    END IF;
    IF k IN ('subject', 'body', 'owner_id') THEN PERFORM crm_private.mebaa_require(true); END IF;
  END LOOP;
  IF p_patch ? 'stage' AND (p_patch->>'stage') NOT IN ('to_email', 'emailed', 'replied', 'meeting', 'proposal', 'signed', 'not_interested') THEN
    RAISE EXCEPTION 'Unknown stage' USING ERRCODE = 'PT422';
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
    owner_id = CASE WHEN p_patch ? 'owner_id' THEN nullif(p_patch->>'owner_id', '')::uuid ELSE owner_id END
  WHERE id = p_id RETURNING * INTO c;
  RETURN crm_private.mebaa_row(c);
END $$;

CREATE OR REPLACE FUNCTION public.api_mebaa_note_add(p_company bigint, p_body text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE n public.mebaa_notes;
BEGIN
  PERFORM crm_private.mebaa_require();
  IF coalesce(trim(p_body), '') = '' THEN RAISE EXCEPTION 'Write something first' USING ERRCODE = 'PT422'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.mebaa_companies WHERE id = p_company) THEN RAISE EXCEPTION 'Company not found' USING ERRCODE = 'PT404'; END IF;
  INSERT INTO public.mebaa_notes (company_id, body, created_by) VALUES (p_company, left(trim(p_body), 4000), crm_private.current_employee_id())
  RETURNING * INTO n;
  RETURN jsonb_build_object('id', n.id, 'body', n.body, 'at', n.created_at);
END $$;

-- Add (p_id NULL) or change a meeting. Times are Dubai local. An overlapping planned meeting is refused unless p_force.
CREATE OR REPLACE FUNCTION public.api_mebaa_meeting_save(p_id uuid, p_company bigint, p_date date, p_time time, p_duration int DEFAULT 20,
  p_location text DEFAULT NULL, p_notes text DEFAULT NULL, p_status text DEFAULT 'planned', p_force boolean DEFAULT false) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE m public.mebaa_meetings; clash text; dur int := coalesce(p_duration, 20); st text := coalesce(p_status, 'planned');
BEGIN
  PERFORM crm_private.mebaa_require();
  IF p_company IS NULL OR NOT EXISTS (SELECT 1 FROM public.mebaa_companies WHERE id = p_company) THEN
    RAISE EXCEPTION 'Pick a company' USING ERRCODE = 'PT422';
  END IF;
  IF p_date IS NULL OR p_time IS NULL THEN RAISE EXCEPTION 'Pick a date and a time' USING ERRCODE = 'PT422'; END IF;
  IF dur NOT BETWEEN 5 AND 240 THEN RAISE EXCEPTION 'Length must be 5 to 240 minutes' USING ERRCODE = 'PT422'; END IF;
  IF st NOT IN ('planned', 'done', 'missed', 'cancelled') THEN RAISE EXCEPTION 'Unknown status' USING ERRCODE = 'PT422'; END IF;
  IF st = 'planned' AND NOT coalesce(p_force, false) THEN
    SELECT c.company || ' at ' || to_char(o.start_time, 'HH24:MI') INTO clash
      FROM public.mebaa_meetings o LEFT JOIN public.mebaa_companies c ON c.id = o.company_id
     WHERE o.status = 'planned' AND o.meet_date = p_date AND o.id IS DISTINCT FROM p_id
       AND o.start_time < p_time + make_interval(mins => dur)
       AND p_time < o.start_time + make_interval(mins => o.duration_min)
     ORDER BY o.start_time LIMIT 1;
    IF clash IS NOT NULL THEN RAISE EXCEPTION 'This overlaps with %', clash USING ERRCODE = 'PT409'; END IF;
  END IF;
  IF p_id IS NULL THEN
    INSERT INTO public.mebaa_meetings (company_id, meet_date, start_time, duration_min, location, notes, status, created_by)
    VALUES (p_company, p_date, p_time, dur, nullif(trim(p_location), ''), nullif(trim(p_notes), ''), st, crm_private.current_employee_id())
    RETURNING * INTO m;
  ELSE
    UPDATE public.mebaa_meetings SET company_id = p_company, meet_date = p_date, start_time = p_time, duration_min = dur,
      location = nullif(trim(p_location), ''), notes = nullif(trim(p_notes), ''), status = st
     WHERE id = p_id RETURNING * INTO m;
    IF NOT FOUND THEN RAISE EXCEPTION 'Meeting not found' USING ERRCODE = 'PT404'; END IF;
  END IF;
  IF st IN ('planned', 'done') THEN
    UPDATE public.mebaa_companies SET stage = crm_private.mebaa_forward(stage, 'meeting')
     WHERE id = p_company AND stage IS DISTINCT FROM crm_private.mebaa_forward(stage, 'meeting');
  END IF;
  RETURN jsonb_build_object('id', m.id, 'company_id', m.company_id, 'meet_date', m.meet_date, 'start_time', to_char(m.start_time, 'HH24:MI'),
    'duration_min', m.duration_min, 'location', m.location, 'status', m.status, 'notes', m.notes, 'updated_at', m.updated_at);
END $$;

CREATE OR REPLACE FUNCTION public.api_mebaa_meeting_delete(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM crm_private.mebaa_require();
  DELETE FROM public.mebaa_meetings WHERE id = p_id;
END $$;

-- Settings without secrets (manage). Keys: throttle_seconds, max_per_hour, append_to_sent, followup1/2_subject/body, signature.
CREATE OR REPLACE FUNCTION public.api_mebaa_settings() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  PERFORM crm_private.mebaa_require(true);
  RETURN (SELECT jsonb_object_agg(key, value) FROM public.mebaa_settings WHERE key <> 'sender')
    || jsonb_build_object('sender', (SELECT value FROM public.mebaa_settings WHERE key = 'sender'),
                          'password', crm_private.mebaa_secret_meta());
END $$;

CREATE OR REPLACE FUNCTION public.api_mebaa_settings_save(p_patch jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE k text; v jsonb;
BEGIN
  PERFORM crm_private.mebaa_require(true);
  FOR k, v IN SELECT * FROM jsonb_each(coalesce(p_patch, '{}')) LOOP
    IF k = 'throttle_seconds' AND (jsonb_typeof(v) <> 'number' OR v::text::numeric NOT BETWEEN 2 AND 120) THEN
      RAISE EXCEPTION 'Wait between emails: 2 to 120 seconds' USING ERRCODE = 'PT422';
    ELSIF k = 'max_per_hour' AND (jsonb_typeof(v) <> 'number' OR v::text::numeric NOT BETWEEN 1 AND 500) THEN
      RAISE EXCEPTION 'Emails per hour: 1 to 500' USING ERRCODE = 'PT422';
    ELSIF k = 'append_to_sent' AND jsonb_typeof(v) <> 'boolean' THEN
      RAISE EXCEPTION 'append_to_sent must be true or false' USING ERRCODE = 'PT422';
    ELSIF k IN ('followup1_subject', 'followup1_body', 'followup2_subject', 'followup2_body', 'signature') THEN
      IF jsonb_typeof(v) <> 'string' OR trim(v #>> '{}') = '' THEN RAISE EXCEPTION '% cannot be empty', k USING ERRCODE = 'PT422'; END IF;
    ELSIF k NOT IN ('throttle_seconds', 'max_per_hour', 'append_to_sent') THEN
      RAISE EXCEPTION 'Unknown setting %', k USING ERRCODE = 'PT422';
    END IF;
    INSERT INTO public.mebaa_settings (key, value, updated_at, updated_by) VALUES (k, v, now(), crm_private.current_employee_id())
    ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = now(), updated_by = EXCLUDED.updated_by;
  END LOOP;
END $$;

-- The MEBAA mailbox (HIOX). Password goes into Supabase Vault as crm_mebaa_smtp_password and is never returned.
-- p_password NULL or '' keeps the saved one.
CREATE OR REPLACE FUNCTION public.api_mebaa_sender_save(p_cfg jsonb, p_password text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE cur jsonb := coalesce(crm_private.mebaa_setting('sender'), '{}'); nxt jsonb; u text; sid uuid;
BEGIN
  PERFORM crm_private.mebaa_require(true);
  nxt := cur || coalesce(p_cfg, '{}') - 'password';
  u := crm_private.mebaa_clean_email(nxt->>'username');
  IF u IS NULL THEN RAISE EXCEPTION 'Type the mailbox address' USING ERRCODE = 'PT422'; END IF;
  IF u = 'partnership@weoneaviation.in' THEN
    RAISE EXCEPTION 'partnership@weoneaviation.in belongs to FlightBridge AI. Use a separate mailbox for MEBAA.' USING ERRCODE = 'PT422';
  END IF;
  IF coalesce(trim(nxt->>'host'), '') !~ '^[a-z0-9.-]+\.[a-z]{2,}$' THEN RAISE EXCEPTION 'Type the mail server name, e.g. host2.dnsinweb.com' USING ERRCODE = 'PT422'; END IF;
  nxt := nxt || jsonb_build_object('username', u, 'host', lower(trim(nxt->>'host')), 'port', 465,
    'reply_to', coalesce(crm_private.mebaa_clean_email(nullif(nxt->>'reply_to', '')), ''),
    'from_name', left(regexp_replace(coalesce(nxt->>'from_name', ''), '[\r\n"<>]', '', 'g'), 120));
  IF (cur->>'username') IS DISTINCT FROM u OR (cur->>'host') IS DISTINCT FROM (nxt->>'host') THEN
    nxt := nxt || jsonb_build_object('sent_folder', '');        -- a different mailbox: find its Sent folder again
  END IF;
  INSERT INTO public.mebaa_settings (key, value, updated_at, updated_by) VALUES ('sender', nxt, now(), crm_private.current_employee_id())
  ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = now(), updated_by = EXCLUDED.updated_by;
  IF coalesce(p_password, '') <> '' THEN
    SELECT id INTO sid FROM vault.secrets WHERE name = 'crm_mebaa_smtp_password';
    IF sid IS NULL THEN PERFORM vault.create_secret(p_password, 'crm_mebaa_smtp_password', 'MEBAA: HIOX mailbox password (SMTP 465 / IMAP 993)');
    ELSE PERFORM vault.update_secret(sid, p_password); END IF;
  END IF;
  RETURN jsonb_build_object('sender', nxt, 'password', crm_private.mebaa_secret_meta());
END $$;

-- Contacts from a CSV: [{list_no, contact_name, contact_email, contact_phone}]. p_apply = false only checks.
CREATE OR REPLACE FUNCTION public.api_mebaa_import_contacts(p_rows jsonb, p_apply boolean DEFAULT false) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE r jsonb; good jsonb := '[]'; bad jsonb := '[]'; e text; c public.mebaa_companies; n int := 0;
BEGIN
  PERFORM crm_private.mebaa_require(true);
  IF jsonb_typeof(p_rows) <> 'array' THEN RAISE EXCEPTION 'Expected a list of rows' USING ERRCODE = 'PT422'; END IF;
  FOR r IN SELECT * FROM jsonb_array_elements(p_rows) LOOP
    n := n + 1;
    SELECT * INTO c FROM public.mebaa_companies WHERE list_no = CASE WHEN (r->>'list_no') ~ '^\s*\d+\s*$' THEN trim(r->>'list_no')::int END;
    IF NOT FOUND THEN bad := bad || jsonb_build_object('row', n, 'list_no', r->>'list_no', 'reason', 'No company with this number'); CONTINUE; END IF;
    BEGIN
      e := crm_private.mebaa_clean_email(r->>'contact_email');
    EXCEPTION WHEN OTHERS THEN
      bad := bad || jsonb_build_object('row', n, 'list_no', c.list_no, 'company', c.company, 'reason', 'Email does not look right: ' || coalesce(r->>'contact_email', ''));
      CONTINUE;
    END;
    good := good || jsonb_build_object('row', n, 'id', c.id, 'list_no', c.list_no, 'company', c.company,
      'contact_name', nullif(trim(r->>'contact_name'), ''), 'contact_email', e, 'contact_phone', nullif(trim(r->>'contact_phone'), ''),
      'replaces', CASE WHEN c.contact_email IS NOT NULL AND e IS NOT NULL AND c.contact_email <> e THEN c.contact_email END);
  END LOOP;
  IF p_apply THEN
    UPDATE public.mebaa_companies m SET
      contact_name = coalesce(g->>'contact_name', m.contact_name),
      contact_email = coalesce(g->>'contact_email', m.contact_email),
      contact_phone = coalesce(g->>'contact_phone', m.contact_phone)
      FROM jsonb_array_elements(good) g WHERE m.id = (g->>'id')::bigint;
  END IF;
  RETURN jsonb_build_object('good', good, 'bad', bad, 'applied', p_apply);
END $$;

-- =====================================================================================================================
-- 4. Edge Function (crm-mebaa) functions, service_role only
-- =====================================================================================================================
-- Mailbox settings and password, for the Edge Function only.
CREATE OR REPLACE FUNCTION public.svc_mebaa_secrets() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT jsonb_build_object('sender', crm_private.mebaa_setting('sender'),
    'append_to_sent', coalesce(crm_private.mebaa_setting('append_to_sent'), 'true'),
    'password', (SELECT d.decrypted_secret FROM vault.decrypted_secrets d WHERE d.name = 'crm_mebaa_smtp_password' LIMIT 1))
$$;

CREATE OR REPLACE FUNCTION public.svc_mebaa_sent_folder_save(p_folder text) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
  UPDATE public.mebaa_settings SET value = value || jsonb_build_object('sent_folder', coalesce(p_folder, '')), updated_at = now() WHERE key = 'sender'
$$;

-- Claim one email before sending it: checks every rule, writes a 'sending' row (the unique index stops a second one) and
-- returns what to send. PT403/404/409/422/429 errors carry a sentence for the screen.
CREATE OR REPLACE FUNCTION public.svc_mebaa_claim(p_company bigint, p_kind text, p_by uuid DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE c public.mebaa_companies; lim int; used int; oldest timestamptz; subj text; body text; sig text; reply_to text; lid uuid;
BEGIN
  PERFORM crm_private.mebaa_release_stale();
  IF p_kind NOT IN ('first', 'followup1', 'followup2', 'manual') THEN RAISE EXCEPTION 'Unknown email kind' USING ERRCODE = 'PT422'; END IF;
  SELECT * INTO c FROM public.mebaa_companies WHERE id = p_company FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Company not found' USING ERRCODE = 'PT404'; END IF;
  IF c.do_not_contact THEN RAISE EXCEPTION '% is marked "do not contact"', c.company USING ERRCODE = 'PT422'; END IF;
  IF c.contact_email IS NULL THEN RAISE EXCEPTION 'Add an email address for % first', c.company USING ERRCODE = 'PT422'; END IF;
  IF p_kind IN ('followup1', 'followup2') THEN
    IF c.first_sent_at IS NULL OR c.first_message_id IS NULL THEN RAISE EXCEPTION 'Send the first email to % first', c.company USING ERRCODE = 'PT422'; END IF;
    IF c.stage <> 'emailed' THEN RAISE EXCEPTION '% has moved on (%): no follow-up needed', c.company, replace(c.stage, '_', ' ') USING ERRCODE = 'PT422'; END IF;
  END IF;
  IF p_kind = 'first' AND c.first_sent_at IS NOT NULL THEN RAISE EXCEPTION 'The first email to % has already gone', c.company USING ERRCODE = 'PT409'; END IF;
  IF EXISTS (SELECT 1 FROM public.mebaa_email_log WHERE company_id = p_company AND status = 'sending') THEN
    RAISE EXCEPTION 'An email to % is being sent right now', c.company USING ERRCODE = 'PT409';
  END IF;
  lim := coalesce((crm_private.mebaa_setting('max_per_hour'))::text::int, 40);
  SELECT count(*), min(sent_at) INTO used, oldest FROM public.mebaa_email_log
   WHERE status IN ('sending', 'sent') AND sent_at > now() - interval '1 hour';
  IF used >= lim THEN
    RAISE EXCEPTION 'Hourly limit reached (% emails). Next one possible in % min', lim,
      greatest(1, ceil(extract(epoch FROM (oldest + interval '1 hour' - now())) / 60)::int) USING ERRCODE = 'PT429';
  END IF;
  sig := coalesce(crm_private.mebaa_setting('signature') #>> '{}', '');
  IF p_kind IN ('first', 'manual') THEN
    subj := c.subject; body := c.body;
  ELSE
    subj := coalesce(crm_private.mebaa_setting(p_kind || '_subject') #>> '{}', 'Re: {subject}');
    body := coalesce(crm_private.mebaa_setting(p_kind || '_body') #>> '{}', '');
    subj := replace(replace(subj, '{subject}', regexp_replace(coalesce(c.subject, ''), '^\s*(re:\s*)+', '', 'i')), '{company}', c.company);
    body := replace(replace(replace(body, '{signature}', sig), '{company}', c.company), '{subject}', coalesce(c.subject, ''));
  END IF;
  IF coalesce(trim(subj), '') = '' OR coalesce(trim(body), '') = '' THEN RAISE EXCEPTION 'The email for % has no subject or text', c.company USING ERRCODE = 'PT422'; END IF;
  BEGIN
    INSERT INTO public.mebaa_email_log (company_id, kind, to_email, subject, status, claimed_at, sent_at, sent_by)
    VALUES (p_company, p_kind, c.contact_email, subj, 'sending', now(), now(), p_by) RETURNING id INTO lid;
  EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'This email to % has already gone', c.company USING ERRCODE = 'PT409';
  END;
  reply_to := nullif(crm_private.mebaa_setting('sender')->>'reply_to', '');
  RETURN jsonb_build_object('log_id', lid, 'company', c.company, 'to', c.contact_email, 'subject', subj, 'body', body,
    'in_reply_to', CASE WHEN p_kind IN ('followup1', 'followup2') THEN c.first_message_id END, 'reply_to', reply_to);
END $$;

-- After the SMTP answer: sent or failed. A first email moves the company to 'emailed' and sets both follow-up dates (IST).
CREATE OR REPLACE FUNCTION public.svc_mebaa_finish(p_log uuid, p_ok boolean, p_message_id text DEFAULT NULL, p_error text DEFAULT NULL,
  p_warning text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE l public.mebaa_email_log; c public.mebaa_companies; d date := crm_private.mebaa_today_ist();
BEGIN
  UPDATE public.mebaa_email_log SET status = CASE WHEN p_ok THEN 'sent' ELSE 'failed' END, message_id = p_message_id,
         error = left(p_error, 500), warning = left(p_warning, 300), sent_at = now()
   WHERE id = p_log AND status = 'sending' RETURNING * INTO l;
  IF NOT FOUND THEN RAISE EXCEPTION 'No email waiting with that id' USING ERRCODE = 'PT404'; END IF;
  IF p_ok THEN
    IF l.kind = 'first' THEN
      UPDATE public.mebaa_companies SET first_sent_at = now(), first_message_id = p_message_id,
        stage = crm_private.mebaa_forward(stage, 'emailed'), followup1_due = d + 3, followup2_due = d + 10
       WHERE id = l.company_id RETURNING * INTO c;
    ELSIF l.kind = 'followup1' THEN
      UPDATE public.mebaa_companies SET followup1_sent_at = now() WHERE id = l.company_id RETURNING * INTO c;
    ELSIF l.kind = 'followup2' THEN
      UPDATE public.mebaa_companies SET followup2_sent_at = now() WHERE id = l.company_id RETURNING * INTO c;
    ELSE
      SELECT * INTO c FROM public.mebaa_companies WHERE id = l.company_id;
    END IF;
  ELSE
    SELECT * INTO c FROM public.mebaa_companies WHERE id = l.company_id;
  END IF;
  RETURN crm_private.mebaa_row(c);
END $$;

-- Addresses to look for in the inbox, 20 at a time.
CREATE OR REPLACE FUNCTION public.svc_mebaa_reply_targets(p_offset int DEFAULT 0, p_limit int DEFAULT 20) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT jsonb_build_object(
    'since', (SELECT min(first_sent_at) FROM public.mebaa_companies WHERE first_sent_at IS NOT NULL),
    'total', (SELECT count(*) FROM public.mebaa_companies WHERE first_sent_at IS NOT NULL AND contact_email IS NOT NULL),
    'items', coalesce((SELECT jsonb_agg(jsonb_build_object('id', id, 'email', contact_email, 'after', first_sent_at, 'seen', last_reply_at) ORDER BY id)
      FROM (SELECT id, contact_email, first_sent_at, last_reply_at FROM public.mebaa_companies
             WHERE first_sent_at IS NOT NULL AND contact_email IS NOT NULL ORDER BY id OFFSET greatest(p_offset, 0) LIMIT least(greatest(p_limit, 1), 50)) z), '[]'))
$$;

-- Replies found: [{id, at, no}]. 'no' = the reply looks like a no: only suggested, a person confirms.
CREATE OR REPLACE FUNCTION public.svc_mebaa_reply_found(p_items jsonb) RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE i jsonb; n int := 0; at_ timestamptz;
BEGIN
  FOR i IN SELECT * FROM jsonb_array_elements(coalesce(p_items, '[]')) LOOP
    at_ := coalesce((i->>'at')::timestamptz, now());
    UPDATE public.mebaa_companies SET
      last_reply_at = greatest(coalesce(last_reply_at, at_), at_),
      stage = CASE WHEN stage = 'emailed' THEN 'replied' ELSE stage END,
      dnc_suggested = CASE WHEN coalesce((i->>'no')::boolean, false) AND NOT do_not_contact
                            AND (last_reply_at IS NULL OR at_ > last_reply_at) THEN true ELSE dnc_suggested END
     WHERE id = (i->>'id')::bigint AND (last_reply_at IS NULL OR at_ > last_reply_at OR stage = 'emailed');
    IF FOUND THEN n := n + 1; END IF;
  END LOOP;
  RETURN n;
END $$;

-- =====================================================================================================================
-- 5. Vault page: MEBAA entry (wraps the current api_vault_overview, as 116 did; the down migration restores it)
-- =====================================================================================================================
DO $$
BEGIN
  IF to_regprocedure('public.api_vault_overview_pre159()') IS NULL AND to_regprocedure('public.api_vault_overview()') IS NOT NULL THEN
    ALTER FUNCTION public.api_vault_overview() RENAME TO api_vault_overview_pre159;
  END IF;
END $$;
DO $$
BEGIN
  IF to_regprocedure('public.api_vault_overview_pre159()') IS NOT NULL THEN
    EXECUTE $f$
      CREATE OR REPLACE FUNCTION public.api_vault_overview() RETURNS jsonb
      LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $b$
      DECLARE o jsonb := public.api_vault_overview_pre159();
      BEGIN
        RETURN o || jsonb_build_object('mebaa', jsonb_build_object(
          'smtp_password', crm_private.mebaa_secret_meta(),
          'username', crm_private.mebaa_setting('sender')->>'username',
          'host', crm_private.mebaa_setting('sender')->>'host'));
      END $b$;
      REVOKE ALL ON FUNCTION public.api_vault_overview() FROM PUBLIC, anon;
      GRANT EXECUTE ON FUNCTION public.api_vault_overview() TO authenticated;
      REVOKE ALL ON FUNCTION public.api_vault_overview_pre159() FROM PUBLIC, anon, authenticated;
    $f$;
  END IF;
END $$;

-- =====================================================================================================================
-- 6. Grants
-- =====================================================================================================================
DO $$
DECLARE f regprocedure;
BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
            WHERE n.nspname = 'public' AND p.proname LIKE 'api\_mebaa\_%' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', f);
  END LOOP;
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
            WHERE n.nspname = 'public' AND p.proname LIKE 'svc\_mebaa\_%' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', f);
  END LOOP;
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
            WHERE n.nspname = 'crm_private' AND p.proname LIKE 'mebaa\_%' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
  END LOOP;
END $$;
