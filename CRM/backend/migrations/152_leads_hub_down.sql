-- Undo 152: drop the hub and demo confirm; put back api_leads_today without tomorrow's demos.
DROP FUNCTION IF EXISTS public.api_leads_hub();
DROP FUNCTION IF EXISTS public.api_demo_confirm(uuid, boolean);
ALTER TABLE public.demo_class DROP COLUMN IF EXISTS confirmed_at;

CREATE OR REPLACE FUNCTION public.api_leads_today() RETURNS json
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE sales boolean := crm_private.is_sales_or_admin(); ads boolean := crm_private.ads_can_view();
        eod timestamptz := ((now() AT TIME ZONE 'Asia/Kolkata')::date + 1)::timestamp AT TIME ZONE 'Asia/Kolkata';
        sod timestamptz := ((now() AT TIME ZONE 'Asia/Kolkata')::date)::timestamp AT TIME ZONE 'Asia/Kolkata';
BEGIN
  PERFORM crm_private.require_employee();
  RETURN coalesce((SELECT json_agg(x ORDER BY x.at) FROM (
    SELECT 'call' AS type, f.id, CASE WHEN f.lead_id IS NOT NULL THEN 'lead' ELSE 'ads' END AS kind,
           coalesce(f.lead_id, f.ads_lead_id) AS lead_id, coalesce(l.name, a.name) AS name, coalesce(l.phone, a.phone_e164) AS phone,
           f.due_date AS at, f.has_time, f.reason AS detail, NULL::text AS mode, NULL::text AS meet_link,
           f.due_date < sod AS overdue, e.name AS owner
      FROM public.followup f
 LEFT JOIN public.lead l ON l.id = f.lead_id
 LEFT JOIN public.ads_lead a ON a.id = f.ads_lead_id AND a.deleted_at IS NULL
 LEFT JOIN public.employee e ON e.id = coalesce(l.assigned_to, a.owner_employee_id)
     WHERE NOT coalesce(f.done, false) AND f.due_date < eod
       AND ((f.lead_id IS NOT NULL AND sales AND NOT coalesce(l.closed, false)) OR (a.id IS NOT NULL AND ads))
    UNION ALL
    SELECT 'demo', d.id, CASE WHEN d.lead_id IS NOT NULL THEN 'lead' ELSE 'ads' END, coalesce(d.lead_id, d.ads_lead_id),
           coalesce(l.name, a.name), coalesce(l.phone, a.phone_e164), d.scheduled_at, d.has_time,
           coalesce(d.place, d.note), d.mode, d.meet_link, d.scheduled_at < sod, e.name
      FROM public.demo_class d
 LEFT JOIN public.lead l ON l.id = d.lead_id
 LEFT JOIN public.ads_lead a ON a.id = d.ads_lead_id AND a.deleted_at IS NULL
 LEFT JOIN public.employee e ON e.id = coalesce(l.assigned_to, a.owner_employee_id)
     WHERE d.status = 'scheduled' AND d.scheduled_at < eod AND d.scheduled_at >= sod - interval '7 days'
       AND ((d.lead_id IS NOT NULL AND sales) OR (a.id IS NOT NULL AND ads))) x), '[]');
END $$;
