-- Undo 160_mebaa_industries.sql (and its seed). Companies added by 160b (list_no > 128) are removed.
DELETE FROM public.mebaa_companies WHERE list_no > 128 AND first_sent_at IS NULL;
DROP FUNCTION IF EXISTS public.api_mebaa_draft(bigint, text);
DROP FUNCTION IF EXISTS public.api_mebaa_industry_save(text, jsonb);
DROP FUNCTION IF EXISTS public.api_mebaa_industries();
DROP FUNCTION IF EXISTS crm_private.mebaa_compose(text, text, text, boolean);
ALTER TABLE public.mebaa_companies DROP COLUMN IF EXISTS industry CASCADE, DROP COLUMN IF EXISTS industry_checked,
  DROP COLUMN IF EXISTS country, DROP COLUMN IF EXISTS website, DROP COLUMN IF EXISTS exhibitor;
DROP TABLE IF EXISTS public.mebaa_industries;
-- Restore the 159 versions of the three functions 160 changed.
CREATE OR REPLACE FUNCTION crm_private.mebaa_row(c public.mebaa_companies) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT jsonb_build_object('id', c.id, 'list_no', c.list_no, 'company', c.company, 'category', c.category, 'tier', c.tier,
    'priority', c.priority, 'contact_name', c.contact_name, 'contact_email', c.contact_email, 'contact_phone', c.contact_phone,
    'stand', c.stand, 'stage', c.stage, 'next_step', c.next_step, 'subject', c.subject, 'note', c.note,
    'first_sent_at', c.first_sent_at, 'followup1_due', c.followup1_due, 'followup1_sent_at', c.followup1_sent_at,
    'followup2_due', c.followup2_due, 'followup2_sent_at', c.followup2_sent_at, 'do_not_contact', c.do_not_contact,
    'dnc_suggested', c.dnc_suggested, 'last_reply_at', c.last_reply_at, 'updated_at', c.updated_at)
$$;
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
