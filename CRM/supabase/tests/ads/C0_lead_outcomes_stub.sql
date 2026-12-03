-- Local test harness only: the ads_lead columns 151 adds (151 itself needs the full Leads module), so 153 can be tested here.
ALTER TABLE public.ads_lead ADD COLUMN IF NOT EXISTS invalid_reason text;
ALTER TABLE public.ads_lead ADD COLUMN IF NOT EXISTS lost_reason text;
ALTER TABLE public.ads_lead ADD COLUMN IF NOT EXISTS unreachable_at timestamptz;
