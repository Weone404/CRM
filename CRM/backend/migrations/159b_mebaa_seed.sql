-- MEBAA 2026: tables + 128 companies. Run once in Supabase SQL Editor.

create table if not exists public.mebaa_companies (
  id bigserial primary key,
  list_no int unique not null,
  company text not null,
  category text,
  tier text,
  priority text,
  contact_name text,
  contact_email text,
  contact_phone text,
  stand text,
  stage text not null default 'to_email' check (stage in ('to_email','emailed','replied','meeting','proposal','signed','not_interested')),
  subject text,
  body text,
  first_sent_at timestamptz,
  followup1_due date,
  followup1_sent_at timestamptz,
  followup2_due date,
  followup2_sent_at timestamptz,
  next_step text,
  note text,
  updated_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);

create table if not exists public.mebaa_meetings (
  id uuid primary key default gen_random_uuid(),
  company_id bigint references public.mebaa_companies(id) on delete cascade,
  meet_date date not null check (meet_date between '2026-12-08' and '2026-12-10'),
  start_time time not null,
  duration_min int not null default 20,
  location text,
  status text not null default 'planned' check (status in ('planned','done','missed','cancelled')),
  notes text,
  created_by uuid,
  created_at timestamptz not null default now()
);

create table if not exists public.mebaa_notes (
  id uuid primary key default gen_random_uuid(),
  company_id bigint references public.mebaa_companies(id) on delete cascade,
  body text not null,
  created_by uuid,
  created_at timestamptz not null default now()
);

create table if not exists public.mebaa_email_log (
  id uuid primary key default gen_random_uuid(),
  company_id bigint references public.mebaa_companies(id) on delete cascade,
  kind text not null check (kind in ('first','followup1','followup2','manual')),
  to_email text not null,
  subject text not null,
  gmail_message_id text,
  status text not null default 'sent' check (status in ('sent','failed')),
  error text,
  sent_at timestamptz not null default now()
);

alter table public.mebaa_companies enable row level security;
alter table public.mebaa_meetings enable row level security;
alter table public.mebaa_notes enable row level security;
alter table public.mebaa_email_log enable row level security;

insert into public.mebaa_companies (list_no, company, category, tier, priority, subject, body, note) values

(1, $q$Gulfstream Aerospace$q$, $q$Business Aircraft Manufacturer$q$, $q$A – Setup$q$, $q$A$q$, $q$Gulfstream Aerospace in India: we handle setup, approvals and on-ground support – MEBAA 2026$q$, $q$Dear Gulfstream Aerospace Team,

Gulfstream's large-cabin, long-range jets are among the most requested aircraft by business travellers flying between India, the Gulf and Europe.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India's operators need faster local access to service, spares, crews and DGCA approvals. A strong India presence, whether a service centre, parts depot or representative office, is how manufacturers win that business.

What we would handle for Gulfstream Aerospace in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA coordination for aircraft imports, type acceptance, registration and approval of your India service network
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

As licensed engineers and pilots, we bring hands-on experience of how your aircraft are operated and maintained in India.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(2, $q$Embraer Executive Jets$q$, $q$Business Aircraft Manufacturer$q$, $q$A – Setup$q$, $q$A$q$, $q$Embraer Executive Jets in India: we handle setup, approvals and on-ground support – MEBAA 2026$q$, $q$Dear Embraer Executive Jets Team,

Embraer's Phenom and Praetor families suit the regional and mid-range missions that Indian business travellers fly most.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India's operators need faster local access to service, spares, crews and DGCA approvals. A strong India presence, whether a service centre, parts depot or representative office, is how manufacturers win that business.

What we would handle for Embraer Executive Jets in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA coordination for aircraft imports, type acceptance, registration and approval of your India service network
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

As licensed engineers and pilots, we bring hands-on experience of how your aircraft are operated and maintained in India.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(3, $q$Textron Aviation$q$, $q$Business Aircraft Manufacturer$q$, $q$A – Setup$q$, $q$A$q$, $q$Textron Aviation in India: we handle setup, approvals and on-ground support – MEBAA 2026$q$, $q$Dear Textron Aviation Team,

Textron Aviation's Cessna Citation jets and Beechcraft King Air turboprops are a natural fit for India's corporate and charter missions.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India's operators need faster local access to service, spares, crews and DGCA approvals. A strong India presence, whether a service centre, parts depot or representative office, is how manufacturers win that business.

What we would handle for Textron Aviation in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA coordination for aircraft imports, type acceptance, registration and approval of your India service network
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

As licensed engineers and pilots, we bring hands-on experience of how your aircraft are operated and maintained in India.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(4, $q$Pilatus Aircraft$q$, $q$Business Aircraft Manufacturer$q$, $q$A – Setup$q$, $q$A$q$, $q$Pilatus Aircraft in India: we handle setup, approvals and on-ground support – MEBAA 2026$q$, $q$Dear Pilatus Aircraft Team,

The PC-12 and PC-24, with their short and semi-prepared runway ability, match well with India's many smaller airfields.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India's operators need faster local access to service, spares, crews and DGCA approvals. A strong India presence, whether a service centre, parts depot or representative office, is how manufacturers win that business.

What we would handle for Pilatus Aircraft in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA coordination for aircraft imports, type acceptance, registration and approval of your India service network
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

As licensed engineers and pilots, we bring hands-on experience of how your aircraft are operated and maintained in India.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(5, $q$Daher$q$, $q$Aircraft Manufacturer$q$, $q$A – Setup$q$, $q$A$q$, $q$Daher in India: we handle setup, approvals and on-ground support – MEBAA 2026$q$, $q$Dear Daher Team,

Daher's TBM turboprops and Kodiak utility aircraft are well suited to owner-flown, utility and regional connectivity missions in India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India's operators need faster local access to service, spares, crews and DGCA approvals. A strong India presence, whether a service centre, parts depot or representative office, is how manufacturers win that business.

What we would handle for Daher in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA coordination for aircraft imports, type acceptance, registration and approval of your India service network
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

As licensed engineers and pilots, we bring hands-on experience of how your aircraft are operated and maintained in India.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(6, $q$ATR$q$, $q$Regional Aircraft Manufacturer$q$, $q$A – Setup$q$, $q$B$q$, $q$ATR in India: we handle setup, approvals and on-ground support – MEBAA 2026$q$, $q$Dear ATR Team,

ATR turboprops already carry passengers on Indian regional routes, and regional connectivity remains a priority in India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India's operators need faster local access to service, spares, crews and DGCA approvals. A strong India presence, whether a service centre, parts depot or representative office, is how manufacturers win that business.

What we would handle for ATR in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA coordination for aircraft imports, type acceptance, registration and approval of your India service network
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

As licensed engineers and pilots, we bring hands-on experience of how your aircraft are operated and maintained in India.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(7, $q$Leonardo Helicopters$q$, $q$Helicopter Manufacturer$q$, $q$A – Setup$q$, $q$A$q$, $q$Leonardo Helicopters in India: we handle setup, approvals and on-ground support – MEBAA 2026$q$, $q$Dear Leonardo Helicopters Team,

Leonardo's AW family serves offshore, VIP and emergency missions that are growing in India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India's operators need faster local access to service, spares, crews and DGCA approvals. A strong India presence, whether a service centre, parts depot or representative office, is how manufacturers win that business.

What we would handle for Leonardo Helicopters in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA coordination for aircraft imports, type acceptance, registration and approval of your India service network
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

As licensed engineers and pilots, we bring hands-on experience of how your aircraft are operated and maintained in India.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(8, $q$Airbus Helicopters$q$, $q$Helicopter Manufacturer$q$, $q$A – Setup$q$, $q$A$q$, $q$Airbus Helicopters in India: we handle setup, approvals and on-ground support – MEBAA 2026$q$, $q$Dear Airbus Helicopters Team,

Airbus helicopters such as the H125 and H145 are widely used for charter, pilgrimage and utility flying in India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India's operators need faster local access to service, spares, crews and DGCA approvals. A strong India presence, whether a service centre, parts depot or representative office, is how manufacturers win that business.

What we would handle for Airbus Helicopters in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA coordination for aircraft imports, type acceptance, registration and approval of your India service network
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

As licensed engineers and pilots, we bring hands-on experience of how your aircraft are operated and maintained in India.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(9, $q$Bell Textron$q$, $q$Helicopter Manufacturer$q$, $q$A – Setup$q$, $q$A$q$, $q$Bell Textron in India: we handle setup, approvals and on-ground support – MEBAA 2026$q$, $q$Dear Bell Textron Team,

Bell's 407 and 505 are popular choices for corporate, charter and training operations, a segment with clear room to grow in India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India's operators need faster local access to service, spares, crews and DGCA approvals. A strong India presence, whether a service centre, parts depot or representative office, is how manufacturers win that business.

What we would handle for Bell Textron in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA coordination for aircraft imports, type acceptance, registration and approval of your India service network
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

As licensed engineers and pilots, we bring hands-on experience of how your aircraft are operated and maintained in India.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(10, $q$Sikorsky$q$, $q$Helicopter Manufacturer$q$, $q$A – Setup$q$, $q$B$q$, $q$Sikorsky in India: we handle setup, approvals and on-ground support – MEBAA 2026$q$, $q$Dear Sikorsky Team,

Sikorsky's S-76 and S-92 have a strong reputation in VIP and offshore operations, both of which matter in the Indian market.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India's operators need faster local access to service, spares, crews and DGCA approvals. A strong India presence, whether a service centre, parts depot or representative office, is how manufacturers win that business.

What we would handle for Sikorsky in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA coordination for aircraft imports, type acceptance, registration and approval of your India service network
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

As licensed engineers and pilots, we bring hands-on experience of how your aircraft are operated and maintained in India.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(11, $q$Boeing Global Services$q$, $q$Aircraft Support & Engineering$q$, $q$A – Setup$q$, $q$B$q$, $q$Boeing Global Services in India: we handle setup, approvals and on-ground support – MEBAA 2026$q$, $q$Dear Boeing Global Services Team,

Boeing Global Services supports a large and growing Boeing fleet operated by Indian airlines.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India's operators need faster local access to service, spares, crews and DGCA approvals. A strong India presence, whether a service centre, parts depot or representative office, is how manufacturers win that business.

What we would handle for Boeing Global Services in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA coordination for aircraft imports, type acceptance, registration and approval of your India service network
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

As licensed engineers and pilots, we bring hands-on experience of how your aircraft are operated and maintained in India.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(12, $q$Lufthansa Technik$q$, $q$Aircraft Maintenance & Engineering$q$, $q$A – Setup$q$, $q$A$q$, $q$Lufthansa Technik in India: 100% ownership allowed for MROs, we handle the paperwork – MEBAA 2026$q$, $q$Dear Lufthansa Technik Team,

Lufthansa Technik's MRO, component and VIP completion capabilities are a benchmark for operators worldwide, including in India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of MRO businesses under the automatic route, so no prior government approval is needed for the investment. Indian airlines and operators still send much of their maintenance abroad, which makes a local presence a real opportunity.

What we would handle for Lufthansa Technik in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA CAR-145 approval support, plus customs and duty paperwork for parts and tooling
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

Our team has hands-on experience in aircraft maintenance engineering, and I hold AME licences under DGCA, FAA and EASA.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(13, $q$Jet Aviation$q$, $q$MRO & Aircraft Maintenance$q$, $q$A – Setup$q$, $q$A$q$, $q$Jet Aviation in India: 100% ownership allowed for MROs, we handle the paperwork – MEBAA 2026$q$, $q$Dear Jet Aviation Team,

Jet Aviation's maintenance, completions and FBO services cover exactly what Indian business jet owners look for abroad.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of MRO businesses under the automatic route, so no prior government approval is needed for the investment. Indian airlines and operators still send much of their maintenance abroad, which makes a local presence a real opportunity.

What we would handle for Jet Aviation in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA CAR-145 approval support, plus customs and duty paperwork for parts and tooling
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

Our team has hands-on experience in aircraft maintenance engineering, and I hold AME licences under DGCA, FAA and EASA.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(14, $q$ExecuJet MRO Services$q$, $q$Aircraft Maintenance$q$, $q$A – Setup$q$, $q$A$q$, $q$ExecuJet MRO Services in India: 100% ownership allowed for MROs, we handle the paperwork – MEBAA 2026$q$, $q$Dear ExecuJet MRO Services Team,

ExecuJet MRO Services' business jet maintenance network is well placed to serve Indian operators flying between South Asia and the Gulf.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of MRO businesses under the automatic route, so no prior government approval is needed for the investment. Indian airlines and operators still send much of their maintenance abroad, which makes a local presence a real opportunity.

What we would handle for ExecuJet MRO Services in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA CAR-145 approval support, plus customs and duty paperwork for parts and tooling
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

Our team has hands-on experience in aircraft maintenance engineering, and I hold AME licences under DGCA, FAA and EASA.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(15, $q$AMAC Aerospace$q$, $q$Aircraft Maintenance & VIP Completion$q$, $q$A – Setup$q$, $q$A$q$, $q$AMAC Aerospace in India: 100% ownership allowed for MROs, we handle the paperwork – MEBAA 2026$q$, $q$Dear AMAC Aerospace Team,

AMAC Aerospace's VIP completion and maintenance work for wide-body and narrow-body aircraft is highly relevant to Indian VVIP and private owners.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of MRO businesses under the automatic route, so no prior government approval is needed for the investment. Indian airlines and operators still send much of their maintenance abroad, which makes a local presence a real opportunity.

What we would handle for AMAC Aerospace in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA CAR-145 approval support, plus customs and duty paperwork for parts and tooling
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

Our team has hands-on experience in aircraft maintenance engineering, and I hold AME licences under DGCA, FAA and EASA.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(16, $q$StandardAero$q$, $q$Engine & Aircraft Maintenance$q$, $q$A – Setup$q$, $q$A$q$, $q$StandardAero in India: 100% ownership allowed for MROs, we handle the paperwork – MEBAA 2026$q$, $q$Dear StandardAero Team,

StandardAero's engine and airframe MRO capabilities cover many of the engine types flying in Indian business and regional aviation.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of MRO businesses under the automatic route, so no prior government approval is needed for the investment. Indian airlines and operators still send much of their maintenance abroad, which makes a local presence a real opportunity.

What we would handle for StandardAero in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA CAR-145 approval support, plus customs and duty paperwork for parts and tooling
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

Our team has hands-on experience in aircraft maintenance engineering, and I hold AME licences under DGCA, FAA and EASA.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(17, $q$AAR Corp$q$, $q$Aviation MRO & Parts Supply$q$, $q$A – Setup$q$, $q$A$q$, $q$AAR Corp in India: 100% ownership allowed for MROs, we handle the paperwork – MEBAA 2026$q$, $q$Dear AAR Corp Team,

AAR's combination of parts supply, MRO and integrated solutions fits the needs of fast-growing Indian airlines and operators.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of MRO businesses under the automatic route, so no prior government approval is needed for the investment. Indian airlines and operators still send much of their maintenance abroad, which makes a local presence a real opportunity.

What we would handle for AAR Corp in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA CAR-145 approval support, plus customs and duty paperwork for parts and tooling
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

Our team has hands-on experience in aircraft maintenance engineering, and I hold AME licences under DGCA, FAA and EASA.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(18, $q$GA Telesis$q$, $q$Aircraft Components & MRO$q$, $q$A – Setup$q$, $q$B$q$, $q$GA Telesis in India: 100% ownership allowed for MROs, we handle the paperwork – MEBAA 2026$q$, $q$Dear GA Telesis Team,

GA Telesis's component, engine and parts solutions address the supply gaps many Indian operators face.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of MRO businesses under the automatic route, so no prior government approval is needed for the investment. Indian airlines and operators still send much of their maintenance abroad, which makes a local presence a real opportunity.

What we would handle for GA Telesis in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA CAR-145 approval support, plus customs and duty paperwork for parts and tooling
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

Our team has hands-on experience in aircraft maintenance engineering, and I hold AME licences under DGCA, FAA and EASA.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(19, $q$SR Technics$q$, $q$Aircraft Engine Maintenance$q$, $q$A – Setup$q$, $q$B$q$, $q$SR Technics in India: 100% ownership allowed for MROs, we handle the paperwork – MEBAA 2026$q$, $q$Dear SR Technics Team,

SR Technics's engine and component maintenance expertise is relevant to the growing fleets of Indian carriers.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of MRO businesses under the automatic route, so no prior government approval is needed for the investment. Indian airlines and operators still send much of their maintenance abroad, which makes a local presence a real opportunity.

What we would handle for SR Technics in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA CAR-145 approval support, plus customs and duty paperwork for parts and tooling
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

Our team has hands-on experience in aircraft maintenance engineering, and I hold AME licences under DGCA, FAA and EASA.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(20, $q$HAECO$q$, $q$Aircraft Maintenance & Engineering$q$, $q$A – Setup$q$, $q$B$q$, $q$HAECO in India: 100% ownership allowed for MROs, we handle the paperwork – MEBAA 2026$q$, $q$Dear HAECO Team,

HAECO's airframe, engine and component services in Asia position it well for Indian airline and business aviation work.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of MRO businesses under the automatic route, so no prior government approval is needed for the investment. Indian airlines and operators still send much of their maintenance abroad, which makes a local presence a real opportunity.

What we would handle for HAECO in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA CAR-145 approval support, plus customs and duty paperwork for parts and tooling
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

Our team has hands-on experience in aircraft maintenance engineering, and I hold AME licences under DGCA, FAA and EASA.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(21, $q$Turkish Technic$q$, $q$Aircraft Maintenance & MRO$q$, $q$A – Setup$q$, $q$B$q$, $q$Turkish Technic in India: 100% ownership allowed for MROs, we handle the paperwork – MEBAA 2026$q$, $q$Dear Turkish Technic Team,

Turkish Technic's MRO capacity and location between Europe and Asia make it a strong option for Indian operators.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of MRO businesses under the automatic route, so no prior government approval is needed for the investment. Indian airlines and operators still send much of their maintenance abroad, which makes a local presence a real opportunity.

What we would handle for Turkish Technic in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA CAR-145 approval support, plus customs and duty paperwork for parts and tooling
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

Our team has hands-on experience in aircraft maintenance engineering, and I hold AME licences under DGCA, FAA and EASA.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(22, $q$Joramco$q$, $q$Aircraft Maintenance & Engineering$q$, $q$A – Setup$q$, $q$B$q$, $q$Joramco in India: 100% ownership allowed for MROs, we handle the paperwork – MEBAA 2026$q$, $q$Dear Joramco Team,

Joramco's heavy maintenance base in Amman is within easy reach of Indian airlines and lessors.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of MRO businesses under the automatic route, so no prior government approval is needed for the investment. Indian airlines and operators still send much of their maintenance abroad, which makes a local presence a real opportunity.

What we would handle for Joramco in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA CAR-145 approval support, plus customs and duty paperwork for parts and tooling
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

Our team has hands-on experience in aircraft maintenance engineering, and I hold AME licences under DGCA, FAA and EASA.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(23, $q$Magnetic MRO$q$, $q$Aircraft Maintenance$q$, $q$A – Setup$q$, $q$B$q$, $q$Magnetic MRO in India: 100% ownership allowed for MROs, we handle the paperwork – MEBAA 2026$q$, $q$Dear Magnetic MRO Team,

Magnetic MRO's base maintenance, component and asset services suit Indian airlines and lessors managing fleet transitions.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of MRO businesses under the automatic route, so no prior government approval is needed for the investment. Indian airlines and operators still send much of their maintenance abroad, which makes a local presence a real opportunity.

What we would handle for Magnetic MRO in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA CAR-145 approval support, plus customs and duty paperwork for parts and tooling
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

Our team has hands-on experience in aircraft maintenance engineering, and I hold AME licences under DGCA, FAA and EASA.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(24, $q$Sabena technics$q$, $q$Aircraft Maintenance & Modification$q$, $q$A – Setup$q$, $q$A$q$, $q$Sabena technics in India: 100% ownership allowed for MROs, we handle the paperwork – MEBAA 2026$q$, $q$Dear Sabena technics Team,

Sabena technics's maintenance, modification and VIP expertise is relevant to Indian government, VIP and commercial operators.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of MRO businesses under the automatic route, so no prior government approval is needed for the investment. Indian airlines and operators still send much of their maintenance abroad, which makes a local presence a real opportunity.

What we would handle for Sabena technics in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA CAR-145 approval support, plus customs and duty paperwork for parts and tooling
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

Our team has hands-on experience in aircraft maintenance engineering, and I hold AME licences under DGCA, FAA and EASA.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(25, $q$ST Engineering Aerospace$q$, $q$Aircraft MRO & Engineering$q$, $q$A – Setup$q$, $q$A$q$, $q$ST Engineering Aerospace in India: 100% ownership allowed for MROs, we handle the paperwork – MEBAA 2026$q$, $q$Dear ST Engineering Aerospace Team,

ST Engineering Aerospace's airframe, engine, component and conversion capabilities are relevant to India's growing airline and cargo fleets.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of MRO businesses under the automatic route, so no prior government approval is needed for the investment. Indian airlines and operators still send much of their maintenance abroad, which makes a local presence a real opportunity.

What we would handle for ST Engineering Aerospace in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA CAR-145 approval support, plus customs and duty paperwork for parts and tooling
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

Our team has hands-on experience in aircraft maintenance engineering, and I hold AME licences under DGCA, FAA and EASA.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(26, $q$Aeroman$q$, $q$Aircraft Maintenance & MRO$q$, $q$A – Setup$q$, $q$B$q$, $q$Aeroman in India: 100% ownership allowed for MROs, we handle the paperwork – MEBAA 2026$q$, $q$Dear Aeroman Team,

Aeroman's heavy maintenance experience on narrow-body fleets is relevant to the type of aircraft Indian airlines operate most.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of MRO businesses under the automatic route, so no prior government approval is needed for the investment. Indian airlines and operators still send much of their maintenance abroad, which makes a local presence a real opportunity.

What we would handle for Aeroman in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA CAR-145 approval support, plus customs and duty paperwork for parts and tooling
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

Our team has hands-on experience in aircraft maintenance engineering, and I hold AME licences under DGCA, FAA and EASA.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(27, $q$Comlux$q$, $q$Aircraft Completion & Management$q$, $q$A – Setup$q$, $q$A$q$, $q$Comlux in India: 100% ownership allowed for MROs, we handle the paperwork – MEBAA 2026$q$, $q$Dear Comlux Team,

Comlux's VIP completion and aircraft management services match the expectations of India's high-net-worth aircraft owners.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of MRO businesses under the automatic route, so no prior government approval is needed for the investment. Indian airlines and operators still send much of their maintenance abroad, which makes a local presence a real opportunity.

What we would handle for Comlux in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA CAR-145 approval support, plus customs and duty paperwork for parts and tooling
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

Our team has hands-on experience in aircraft maintenance engineering, and I hold AME licences under DGCA, FAA and EASA.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(28, $q$Satair$q$, $q$Aircraft Parts & Distribution$q$, $q$A – Setup$q$, $q$A$q$, $q$Satair in India: local entity, stock and sales – we do the paperwork – MEBAA 2026$q$, $q$Dear Satair Team,

Satair's parts and services for Airbus fleets are directly relevant to India, where Airbus aircraft make up a large share of airline fleets.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian operators and MROs want certified parts delivered faster, without long overseas lead times. A local entity, warehouse or authorised distributor in India can close that gap for you.

What we would handle for Satair in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Import, customs and DGCA documentation for certified parts, and AOG coordination
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We work in aircraft spare parts sourcing and maintenance engineering, so we understand both the technical and commercial side of parts supply in India.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(29, $q$Aviall$q$, $q$Aviation Parts & Supply Chain$q$, $q$A – Setup$q$, $q$A$q$, $q$Aviall in India: local entity, stock and sales – we do the paperwork – MEBAA 2026$q$, $q$Dear Aviall Team,

Aviall's parts distribution and supply chain services cover the business and commercial aircraft that Indian operators fly.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian operators and MROs want certified parts delivered faster, without long overseas lead times. A local entity, warehouse or authorised distributor in India can close that gap for you.

What we would handle for Aviall in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Import, customs and DGCA documentation for certified parts, and AOG coordination
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We work in aircraft spare parts sourcing and maintenance engineering, so we understand both the technical and commercial side of parts supply in India.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(30, $q$AJW Group$q$, $q$Aircraft Parts & MRO Support$q$, $q$A – Setup$q$, $q$A$q$, $q$AJW Group in India: local entity, stock and sales – we do the paperwork – MEBAA 2026$q$, $q$Dear AJW Group Team,

AJW's component pooling, repair and parts solutions can reduce downtime for Indian airlines and operators.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian operators and MROs want certified parts delivered faster, without long overseas lead times. A local entity, warehouse or authorised distributor in India can close that gap for you.

What we would handle for AJW Group in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Import, customs and DGCA documentation for certified parts, and AOG coordination
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We work in aircraft spare parts sourcing and maintenance engineering, so we understand both the technical and commercial side of parts supply in India.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(31, $q$AerFin$q$, $q$Aircraft Parts & Engine Solutions$q$, $q$A – Setup$q$, $q$B$q$, $q$AerFin in India: local entity, stock and sales – we do the paperwork – MEBAA 2026$q$, $q$Dear AerFin Team,

AerFin's engine and component trading and leasing solutions suit Indian operators managing engine availability.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian operators and MROs want certified parts delivered faster, without long overseas lead times. A local entity, warehouse or authorised distributor in India can close that gap for you.

What we would handle for AerFin in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Import, customs and DGCA documentation for certified parts, and AOG coordination
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We work in aircraft spare parts sourcing and maintenance engineering, so we understand both the technical and commercial side of parts supply in India.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(32, $q$VSE Aviation$q$, $q$Aircraft Parts Distribution$q$, $q$A – Setup$q$, $q$A$q$, $q$VSE Aviation in India: local entity, stock and sales – we do the paperwork – MEBAA 2026$q$, $q$Dear VSE Aviation Team,

VSE Aviation's parts distribution for business and general aviation fits India's growing private and charter fleet.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian operators and MROs want certified parts delivered faster, without long overseas lead times. A local entity, warehouse or authorised distributor in India can close that gap for you.

What we would handle for VSE Aviation in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Import, customs and DGCA documentation for certified parts, and AOG coordination
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We work in aircraft spare parts sourcing and maintenance engineering, so we understand both the technical and commercial side of parts supply in India.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(33, $q$Aventure Aviation$q$, $q$Aircraft Parts & Trading$q$, $q$A – Setup$q$, $q$B$q$, $q$Aventure Aviation in India: local entity, stock and sales – we do the paperwork – MEBAA 2026$q$, $q$Dear Aventure Aviation Team,

Aventure Aviation's parts trading and inventory solutions can help Indian operators source parts faster.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian operators and MROs want certified parts delivered faster, without long overseas lead times. A local entity, warehouse or authorised distributor in India can close that gap for you.

What we would handle for Aventure Aviation in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Import, customs and DGCA documentation for certified parts, and AOG coordination
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We work in aircraft spare parts sourcing and maintenance engineering, so we understand both the technical and commercial side of parts supply in India.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(34, $q$Proponent$q$, $q$Aircraft Components Distribution$q$, $q$A – Setup$q$, $q$B$q$, $q$Proponent in India: local entity, stock and sales – we do the paperwork – MEBAA 2026$q$, $q$Dear Proponent Team,

Proponent's broad component distribution catalogue matches the wide range of parts Indian MROs and operators need.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian operators and MROs want certified parts delivered faster, without long overseas lead times. A local entity, warehouse or authorised distributor in India can close that gap for you.

What we would handle for Proponent in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Import, customs and DGCA documentation for certified parts, and AOG coordination
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We work in aircraft spare parts sourcing and maintenance engineering, so we understand both the technical and commercial side of parts supply in India.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(35, $q$Setna iO$q$, $q$Aircraft Parts & Engine Solutions$q$, $q$A – Setup$q$, $q$B$q$, $q$Setna iO in India: local entity, stock and sales – we do the paperwork – MEBAA 2026$q$, $q$Dear Setna iO Team,

Setna iO's parts and engine solutions are relevant to Indian operators looking for reliable supply partners.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian operators and MROs want certified parts delivered faster, without long overseas lead times. A local entity, warehouse or authorised distributor in India can close that gap for you.

What we would handle for Setna iO in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Import, customs and DGCA documentation for certified parts, and AOG coordination
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We work in aircraft spare parts sourcing and maintenance engineering, so we understand both the technical and commercial side of parts supply in India.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(36, $q$Liebherr Aerospace$q$, $q$Aircraft Systems & Components$q$, $q$A – Setup$q$, $q$B$q$, $q$Liebherr Aerospace in India: local entity, stock and sales – we do the paperwork – MEBAA 2026$q$, $q$Dear Liebherr Aerospace Team,

Liebherr Aerospace's air management, flight control and landing gear systems fly on many aircraft operated in India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian operators and MROs want certified parts delivered faster, without long overseas lead times. A local entity, warehouse or authorised distributor in India can close that gap for you.

What we would handle for Liebherr Aerospace in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Import, customs and DGCA documentation for certified parts, and AOG coordination
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We work in aircraft spare parts sourcing and maintenance engineering, so we understand both the technical and commercial side of parts supply in India.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(37, $q$Collins Aerospace$q$, $q$Avionics & Aircraft Systems$q$, $q$A – Setup$q$, $q$B$q$, $q$Collins Aerospace in India: local entity, stock and sales – we do the paperwork – MEBAA 2026$q$, $q$Dear Collins Aerospace Team,

Collins Aerospace's avionics, interiors and systems are installed across the Indian airline and business aviation fleet.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian operators and MROs want certified parts delivered faster, without long overseas lead times. A local entity, warehouse or authorised distributor in India can close that gap for you.

What we would handle for Collins Aerospace in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Import, customs and DGCA documentation for certified parts, and AOG coordination
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We work in aircraft spare parts sourcing and maintenance engineering, so we understand both the technical and commercial side of parts supply in India.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(38, $q$Safran$q$, $q$Aircraft Engines & Aviation Systems$q$, $q$A – Setup$q$, $q$B$q$, $q$Safran in India: local entity, stock and sales – we do the paperwork – MEBAA 2026$q$, $q$Dear Safran Team,

Safran's engines and systems power and equip a large part of the fleets flying in India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian operators and MROs want certified parts delivered faster, without long overseas lead times. A local entity, warehouse or authorised distributor in India can close that gap for you.

What we would handle for Safran in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Import, customs and DGCA documentation for certified parts, and AOG coordination
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We work in aircraft spare parts sourcing and maintenance engineering, so we understand both the technical and commercial side of parts supply in India.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(39, $q$Parker Aerospace$q$, $q$Aircraft Components & Systems$q$, $q$A – Setup$q$, $q$B$q$, $q$Parker Aerospace in India: local entity, stock and sales – we do the paperwork – MEBAA 2026$q$, $q$Dear Parker Aerospace Team,

Parker Aerospace's flight control, hydraulic and fuel systems are fitted to many aircraft in Indian service.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian operators and MROs want certified parts delivered faster, without long overseas lead times. A local entity, warehouse or authorised distributor in India can close that gap for you.

What we would handle for Parker Aerospace in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Import, customs and DGCA documentation for certified parts, and AOG coordination
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We work in aircraft spare parts sourcing and maintenance engineering, so we understand both the technical and commercial side of parts supply in India.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(40, $q$Honeywell Aerospace$q$, $q$Aircraft Systems & Avionics$q$, $q$A – Setup$q$, $q$B$q$, $q$Honeywell Aerospace in India: local entity, stock and sales – we do the paperwork – MEBAA 2026$q$, $q$Dear Honeywell Aerospace Team,

Honeywell's avionics, APUs and engines are present across Indian airline, business and helicopter fleets.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian operators and MROs want certified parts delivered faster, without long overseas lead times. A local entity, warehouse or authorised distributor in India can close that gap for you.

What we would handle for Honeywell Aerospace in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Import, customs and DGCA documentation for certified parts, and AOG coordination
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We work in aircraft spare parts sourcing and maintenance engineering, so we understand both the technical and commercial side of parts supply in India.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(41, $q$GE Aerospace$q$, $q$Aircraft Engines & Components$q$, $q$A – Setup$q$, $q$B$q$, $q$GE Aerospace in India: local entity, stock and sales – we do the paperwork – MEBAA 2026$q$, $q$Dear GE Aerospace Team,

GE Aerospace engines power a large part of the commercial and business fleets operating in India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian operators and MROs want certified parts delivered faster, without long overseas lead times. A local entity, warehouse or authorised distributor in India can close that gap for you.

What we would handle for GE Aerospace in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Import, customs and DGCA documentation for certified parts, and AOG coordination
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We work in aircraft spare parts sourcing and maintenance engineering, so we understand both the technical and commercial side of parts supply in India.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(42, $q$Eaton Aerospace$q$, $q$Aircraft Systems & Components$q$, $q$A – Setup$q$, $q$B$q$, $q$Eaton Aerospace in India: local entity, stock and sales – we do the paperwork – MEBAA 2026$q$, $q$Dear Eaton Aerospace Team,

Eaton Aerospace's fuel, hydraulic and electrical systems are part of many aircraft flying in India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian operators and MROs want certified parts delivered faster, without long overseas lead times. A local entity, warehouse or authorised distributor in India can close that gap for you.

What we would handle for Eaton Aerospace in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Import, customs and DGCA documentation for certified parts, and AOG coordination
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We work in aircraft spare parts sourcing and maintenance engineering, so we understand both the technical and commercial side of parts supply in India.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(43, $q$Air Charter Service$q$, $q$Aircraft Charter & Brokerage$q$, $q$A – Setup$q$, $q$A$q$, $q$Air Charter Service in India: charter operations setup and NSOP paperwork – MEBAA 2026$q$, $q$Dear Air Charter Service Team,

Air Charter Service's global charter brokerage regularly moves passengers and cargo to and from India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of non-scheduled (charter) and helicopter operators under the automatic route. Demand for private flying is growing, and the main barrier is the local permits and operational set-up, which we handle.

What we would handle for Air Charter Service in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA NSOP (charter) permit process, flight permissions and operational approvals
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We have hands-on experience in Indian flight operations and maintenance, as pilots and licensed engineers.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(44, $q$PrivateFly$q$, $q$Private Jet Charter$q$, $q$A – Setup$q$, $q$B$q$, $q$PrivateFly in India: charter operations setup and NSOP paperwork – MEBAA 2026$q$, $q$Dear PrivateFly Team,

PrivateFly's online charter model suits India's growing base of first-time private flyers.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of non-scheduled (charter) and helicopter operators under the automatic route. Demand for private flying is growing, and the main barrier is the local permits and operational set-up, which we handle.

What we would handle for PrivateFly in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA NSOP (charter) permit process, flight permissions and operational approvals
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We have hands-on experience in Indian flight operations and maintenance, as pilots and licensed engineers.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(45, $q$AirX Charter$q$, $q$Private Jet Charter$q$, $q$A – Setup$q$, $q$B$q$, $q$AirX Charter in India: charter operations setup and NSOP paperwork – MEBAA 2026$q$, $q$Dear AirX Charter Team,

AirX Charter's VIP and long-range charter fleet serves routes where India is a frequent origin and destination.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of non-scheduled (charter) and helicopter operators under the automatic route. Demand for private flying is growing, and the main barrier is the local permits and operational set-up, which we handle.

What we would handle for AirX Charter in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA NSOP (charter) permit process, flight permissions and operational approvals
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We have hands-on experience in Indian flight operations and maintenance, as pilots and licensed engineers.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(46, $q$Luxaviation$q$, $q$Aircraft Management & Charter$q$, $q$A – Setup$q$, $q$A$q$, $q$Luxaviation in India: charter operations setup and NSOP paperwork – MEBAA 2026$q$, $q$Dear Luxaviation Team,

Luxaviation's aircraft management and charter network is relevant to Indian owners seeking international management standards.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of non-scheduled (charter) and helicopter operators under the automatic route. Demand for private flying is growing, and the main barrier is the local permits and operational set-up, which we handle.

What we would handle for Luxaviation in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA NSOP (charter) permit process, flight permissions and operational approvals
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We have hands-on experience in Indian flight operations and maintenance, as pilots and licensed engineers.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(47, $q$Avcon Jet$q$, $q$Private Aviation & Aircraft Management$q$, $q$A – Setup$q$, $q$B$q$, $q$Avcon Jet in India: charter operations setup and NSOP paperwork – MEBAA 2026$q$, $q$Dear Avcon Jet Team,

Avcon Jet's aircraft management and charter services can benefit from a dependable partner for flights into India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of non-scheduled (charter) and helicopter operators under the automatic route. Demand for private flying is growing, and the main barrier is the local permits and operational set-up, which we handle.

What we would handle for Avcon Jet in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA NSOP (charter) permit process, flight permissions and operational approvals
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We have hands-on experience in Indian flight operations and maintenance, as pilots and licensed engineers.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(48, $q$Air Alsie$q$, $q$Business Aviation & Aircraft Management$q$, $q$A – Setup$q$, $q$B$q$, $q$Air Alsie in India: charter operations setup and NSOP paperwork – MEBAA 2026$q$, $q$Dear Air Alsie Team,

Air Alsie's aircraft management and charter operations can be supported in India by a reliable local partner.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of non-scheduled (charter) and helicopter operators under the automatic route. Demand for private flying is growing, and the main barrier is the local permits and operational set-up, which we handle.

What we would handle for Air Alsie in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA NSOP (charter) permit process, flight permissions and operational approvals
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We have hands-on experience in Indian flight operations and maintenance, as pilots and licensed engineers.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(49, $q$Elit'Avia$q$, $q$Aircraft Management & Charter$q$, $q$A – Setup$q$, $q$B$q$, $q$Elit'Avia in India: charter operations setup and NSOP paperwork – MEBAA 2026$q$, $q$Dear Elit'Avia Team,

Elit'Avia's aircraft management and charter services are relevant to Indian owners and to your clients flying to India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of non-scheduled (charter) and helicopter operators under the automatic route. Demand for private flying is growing, and the main barrier is the local permits and operational set-up, which we handle.

What we would handle for Elit'Avia in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA NSOP (charter) permit process, flight permissions and operational approvals
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We have hands-on experience in Indian flight operations and maintenance, as pilots and licensed engineers.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(50, $q$Fly Victor$q$, $q$Private Jet Charter$q$, $q$A – Setup$q$, $q$B$q$, $q$Fly Victor in India: charter operations setup and NSOP paperwork – MEBAA 2026$q$, $q$Dear Fly Victor Team,

Victor's charter platform serves travellers who increasingly fly between Europe, the Gulf and India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of non-scheduled (charter) and helicopter operators under the automatic route. Demand for private flying is growing, and the main barrier is the local permits and operational set-up, which we handle.

What we would handle for Fly Victor in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA NSOP (charter) permit process, flight permissions and operational approvals
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We have hands-on experience in Indian flight operations and maintenance, as pilots and licensed engineers.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(51, $q$GlobeAir$q$, $q$Private Jet Charter$q$, $q$A – Setup$q$, $q$B$q$, $q$GlobeAir in India: charter operations setup and NSOP paperwork – MEBAA 2026$q$, $q$Dear GlobeAir Team,

GlobeAir's light-jet charter model shows how efficient short-haul private flying can be, a model with potential in India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of non-scheduled (charter) and helicopter operators under the automatic route. Demand for private flying is growing, and the main barrier is the local permits and operational set-up, which we handle.

What we would handle for GlobeAir in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA NSOP (charter) permit process, flight permissions and operational approvals
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We have hands-on experience in Indian flight operations and maintenance, as pilots and licensed engineers.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(52, $q$NetJets$q$, $q$Private Jet Operations$q$, $q$A – Setup$q$, $q$A$q$, $q$NetJets in India: charter operations setup and NSOP paperwork – MEBAA 2026$q$, $q$Dear NetJets Team,

NetJets's fractional ownership model is of growing interest to Indian business leaders and families who fly privately.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of non-scheduled (charter) and helicopter operators under the automatic route. Demand for private flying is growing, and the main barrier is the local permits and operational set-up, which we handle.

What we would handle for NetJets in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA NSOP (charter) permit process, flight permissions and operational approvals
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We have hands-on experience in Indian flight operations and maintenance, as pilots and licensed engineers.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(53, $q$Flexjet$q$, $q$Private Jet Operations$q$, $q$A – Setup$q$, $q$B$q$, $q$Flexjet in India: charter operations setup and NSOP paperwork – MEBAA 2026$q$, $q$Dear Flexjet Team,

Flexjet's fractional and leasing programmes are of growing interest to India's high-net-worth flyers.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of non-scheduled (charter) and helicopter operators under the automatic route. Demand for private flying is growing, and the main barrier is the local permits and operational set-up, which we handle.

What we would handle for Flexjet in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA NSOP (charter) permit process, flight permissions and operational approvals
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We have hands-on experience in Indian flight operations and maintenance, as pilots and licensed engineers.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(54, $q$Air Hamburg$q$, $q$Business Aviation & Charter$q$, $q$A – Setup$q$, $q$B$q$, $q$Air Hamburg in India: charter operations setup and NSOP paperwork – MEBAA 2026$q$, $q$Dear Air Hamburg Team,

Air Hamburg's charter fleet serves routes where Indian travellers are a growing client group.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of non-scheduled (charter) and helicopter operators under the automatic route. Demand for private flying is growing, and the main barrier is the local permits and operational set-up, which we handle.

What we would handle for Air Hamburg in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA NSOP (charter) permit process, flight permissions and operational approvals
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We have hands-on experience in Indian flight operations and maintenance, as pilots and licensed engineers.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(55, $q$Private Jet Services Group$q$, $q$Aircraft Charter & Management$q$, $q$A – Setup$q$, $q$B$q$, $q$Private Jet Services Group in India: charter operations setup and NSOP paperwork – MEBAA 2026$q$, $q$Dear Private Jet Services Group Team,

Private Jet Services Group's charter and management services can be strengthened in India with a reliable local partner.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of non-scheduled (charter) and helicopter operators under the automatic route. Demand for private flying is growing, and the main barrier is the local permits and operational set-up, which we handle.

What we would handle for Private Jet Services Group in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA NSOP (charter) permit process, flight permissions and operational approvals
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We have hands-on experience in Indian flight operations and maintenance, as pilots and licensed engineers.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(56, $q$VistaJet$q$, $q$Private Jet Operations$q$, $q$A – Setup$q$, $q$A$q$, $q$VistaJet in India: charter operations setup and NSOP paperwork – MEBAA 2026$q$, $q$Dear VistaJet Team,

VistaJet's global subscription model already serves many clients flying to and from India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of non-scheduled (charter) and helicopter operators under the automatic route. Demand for private flying is growing, and the main barrier is the local permits and operational set-up, which we handle.

What we would handle for VistaJet in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA NSOP (charter) permit process, flight permissions and operational approvals
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We have hands-on experience in Indian flight operations and maintenance, as pilots and licensed engineers.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(57, $q$RoyalJet$q$, $q$Private Jet Operations$q$, $q$A – Setup$q$, $q$A$q$, $q$RoyalJet in India: charter operations setup and NSOP paperwork – MEBAA 2026$q$, $q$Dear RoyalJet Team,

RoyalJet's VIP fleet in Abu Dhabi operates on routes that frequently include India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of non-scheduled (charter) and helicopter operators under the automatic route. Demand for private flying is growing, and the main barrier is the local permits and operational set-up, which we handle.

What we would handle for RoyalJet in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA NSOP (charter) permit process, flight permissions and operational approvals
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We have hands-on experience in Indian flight operations and maintenance, as pilots and licensed engineers.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(58, $q$Falcon Aviation$q$, $q$Aviation Operations & Charter$q$, $q$A – Setup$q$, $q$A$q$, $q$Falcon Aviation in India: charter operations setup and NSOP paperwork – MEBAA 2026$q$, $q$Dear Falcon Aviation Team,

Falcon Aviation's business jet, helicopter and MRO activities in the UAE sit close to India, one of the region's key markets.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of non-scheduled (charter) and helicopter operators under the automatic route. Demand for private flying is growing, and the main barrier is the local permits and operational set-up, which we handle.

What we would handle for Falcon Aviation in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA NSOP (charter) permit process, flight permissions and operational approvals
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We have hands-on experience in Indian flight operations and maintenance, as pilots and licensed engineers.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(59, $q$Signature Aviation$q$, $q$FBO & Ground Handling$q$, $q$A – Setup$q$, $q$A$q$, $q$Signature Aviation in India: setup, security clearance and DGCA paperwork – MEBAA 2026$q$, $q$Dear Signature Aviation Team,

Signature Aviation's FBO network handles many business aviation flights that start or end in India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of ground handling businesses under the automatic route, subject to security clearance. Business aviation traffic into India keeps rising, and it needs dependable handling and flight support.

What we would handle for Signature Aviation in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Airport, security clearance and DGCA coordination for handling and flight support operations
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We have hands-on experience in Indian flight operations, maintenance and DGCA coordination.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(60, $q$Atlantic Aviation$q$, $q$FBO & Ground Handling$q$, $q$A – Setup$q$, $q$B$q$, $q$Atlantic Aviation in India: setup, security clearance and DGCA paperwork – MEBAA 2026$q$, $q$Dear Atlantic Aviation Team,

Atlantic Aviation's FBO network serves operators and owners who also fly internationally, including to India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of ground handling businesses under the automatic route, subject to security clearance. Business aviation traffic into India keeps rising, and it needs dependable handling and flight support.

What we would handle for Atlantic Aviation in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Airport, security clearance and DGCA coordination for handling and flight support operations
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We have hands-on experience in Indian flight operations, maintenance and DGCA coordination.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(61, $q$Menzies Aviation$q$, $q$Ground Handling$q$, $q$A – Setup$q$, $q$B$q$, $q$Menzies Aviation in India: setup, security clearance and DGCA paperwork – MEBAA 2026$q$, $q$Dear Menzies Aviation Team,

Menzies Aviation's ground handling services cover airline and business aviation needs relevant to India's growing traffic.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of ground handling businesses under the automatic route, subject to security clearance. Business aviation traffic into India keeps rising, and it needs dependable handling and flight support.

What we would handle for Menzies Aviation in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Airport, security clearance and DGCA coordination for handling and flight support operations
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We have hands-on experience in Indian flight operations, maintenance and DGCA coordination.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(62, $q$dnata$q$, $q$Ground Handling & Aviation Services$q$, $q$A – Setup$q$, $q$A$q$, $q$dnata in India: setup, security clearance and DGCA paperwork – MEBAA 2026$q$, $q$Dear dnata Team,

dnata's ground handling and aviation services in Dubai serve a very large volume of India-UAE traffic.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of ground handling businesses under the automatic route, subject to security clearance. Business aviation traffic into India keeps rising, and it needs dependable handling and flight support.

What we would handle for dnata in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Airport, security clearance and DGCA coordination for handling and flight support operations
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We have hands-on experience in Indian flight operations, maintenance and DGCA coordination.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(63, $q$Swissport$q$, $q$Ground Handling & Airport Services$q$, $q$A – Setup$q$, $q$B$q$, $q$Swissport in India: setup, security clearance and DGCA paperwork – MEBAA 2026$q$, $q$Dear Swissport Team,

Swissport's ground and cargo handling network supports airline and business aviation traffic relevant to India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of ground handling businesses under the automatic route, subject to security clearance. Business aviation traffic into India keeps rising, and it needs dependable handling and flight support.

What we would handle for Swissport in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Airport, security clearance and DGCA coordination for handling and flight support operations
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We have hands-on experience in Indian flight operations, maintenance and DGCA coordination.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(64, $q$AviaVIP$q$, $q$VIP Airport Services$q$, $q$A – Setup$q$, $q$B$q$, $q$AviaVIP in India: setup, security clearance and DGCA paperwork – MEBAA 2026$q$, $q$Dear AviaVIP Team,

AviaVIP's VIP airport services match the expectations of Indian VIP and business travellers.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of ground handling businesses under the automatic route, subject to security clearance. Business aviation traffic into India keeps rising, and it needs dependable handling and flight support.

What we would handle for AviaVIP in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Airport, security clearance and DGCA coordination for handling and flight support operations
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We have hands-on experience in Indian flight operations, maintenance and DGCA coordination.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(65, $q$Hadid International Services$q$, $q$Flight Support$q$, $q$A – Setup$q$, $q$B$q$, $q$Hadid International Services in India: setup, security clearance and DGCA paperwork – MEBAA 2026$q$, $q$Dear Hadid International Services Team,

Hadid's flight support and trip planning services handle many flights between the Gulf and India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of ground handling businesses under the automatic route, subject to security clearance. Business aviation traffic into India keeps rising, and it needs dependable handling and flight support.

What we would handle for Hadid International Services in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Airport, security clearance and DGCA coordination for handling and flight support operations
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We have hands-on experience in Indian flight operations, maintenance and DGCA coordination.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(66, $q$Universal Aviation$q$, $q$Flight Support & FBO$q$, $q$A – Setup$q$, $q$B$q$, $q$Universal Aviation in India: setup, security clearance and DGCA paperwork – MEBAA 2026$q$, $q$Dear Universal Aviation Team,

Universal Aviation's ground handling and FBO services support international flights, including those into India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of ground handling businesses under the automatic route, subject to security clearance. Business aviation traffic into India keeps rising, and it needs dependable handling and flight support.

What we would handle for Universal Aviation in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Airport, security clearance and DGCA coordination for handling and flight support operations
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We have hands-on experience in Indian flight operations, maintenance and DGCA coordination.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(67, $q$UAS International Trip Support$q$, $q$Flight Planning & Support$q$, $q$A – Setup$q$, $q$B$q$, $q$UAS International Trip Support in India: setup, security clearance and DGCA paperwork – MEBAA 2026$q$, $q$Dear UAS International Trip Support Team,

UAS's trip support from Dubai covers many flights into India, where reliable local coordination makes a real difference.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of ground handling businesses under the automatic route, subject to security clearance. Business aviation traffic into India keeps rising, and it needs dependable handling and flight support.

What we would handle for UAS International Trip Support in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Airport, security clearance and DGCA coordination for handling and flight support operations
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We have hands-on experience in Indian flight operations, maintenance and DGCA coordination.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(68, $q$Air Routing International$q$, $q$Flight Planning & Dispatch$q$, $q$A – Setup$q$, $q$B$q$, $q$Air Routing International in India: setup, security clearance and DGCA paperwork – MEBAA 2026$q$, $q$Dear Air Routing International Team,

Air Routing's flight planning and dispatch services support international operators flying into India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of ground handling businesses under the automatic route, subject to security clearance. Business aviation traffic into India keeps rising, and it needs dependable handling and flight support.

What we would handle for Air Routing International in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Airport, security clearance and DGCA coordination for handling and flight support operations
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We have hands-on experience in Indian flight operations, maintenance and DGCA coordination.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(69, $q$Universal Weather and Aviation$q$, $q$Flight Planning$q$, $q$A – Setup$q$, $q$B$q$, $q$Universal Weather and Aviation in India: setup, security clearance and DGCA paperwork – MEBAA 2026$q$, $q$Dear Universal Weather and Aviation Team,

Universal Weather and Aviation's trip support helps operators plan flights into complex destinations such as India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of ground handling businesses under the automatic route, subject to security clearance. Business aviation traffic into India keeps rising, and it needs dependable handling and flight support.

What we would handle for Universal Weather and Aviation in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Airport, security clearance and DGCA coordination for handling and flight support operations
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We have hands-on experience in Indian flight operations, maintenance and DGCA coordination.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(70, $q$Jetex$q$, $q$FBO & Flight Support$q$, $q$A – Setup$q$, $q$A$q$, $q$Jetex in India: setup, security clearance and DGCA paperwork – MEBAA 2026$q$, $q$Dear Jetex Team,

Jetex's Dubai-based FBO and trip support network handles many flights to and from India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of ground handling businesses under the automatic route, subject to security clearance. Business aviation traffic into India keeps rising, and it needs dependable handling and flight support.

What we would handle for Jetex in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Airport, security clearance and DGCA coordination for handling and flight support operations
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We have hands-on experience in Indian flight operations, maintenance and DGCA coordination.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(71, $q$Gama Aviation$q$, $q$Aviation Services & Aircraft Management$q$, $q$A – Setup$q$, $q$B$q$, $q$Gama Aviation in India: setup, security clearance and DGCA paperwork – MEBAA 2026$q$, $q$Dear Gama Aviation Team,

Gama Aviation's aircraft management and maintenance services are relevant to owners and operators flying into India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of ground handling businesses under the automatic route, subject to security clearance. Business aviation traffic into India keeps rising, and it needs dependable handling and flight support.

What we would handle for Gama Aviation in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Airport, security clearance and DGCA coordination for handling and flight support operations
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We have hands-on experience in Indian flight operations, maintenance and DGCA coordination.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(72, $q$Harrods Aviation$q$, $q$FBO & Ground Handling$q$, $q$A – Setup$q$, $q$B$q$, $q$Harrods Aviation in India: setup, security clearance and DGCA paperwork – MEBAA 2026$q$, $q$Dear Harrods Aviation Team,

Harrods Aviation's London FBOs welcome many Indian business and VIP travellers.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of ground handling businesses under the automatic route, subject to security clearance. Business aviation traffic into India keeps rising, and it needs dependable handling and flight support.

What we would handle for Harrods Aviation in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Airport, security clearance and DGCA coordination for handling and flight support operations
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We have hands-on experience in Indian flight operations, maintenance and DGCA coordination.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(73, $q$CAE$q$, $q$Pilot Training & Flight Simulation$q$, $q$A – Setup$q$, $q$A$q$, $q$CAE in India: training partnership or your own academy – MEBAA 2026$q$, $q$Dear CAE Team,

CAE's simulation and pilot training network is a key part of how airlines source and train new pilots, including in India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of flying training and technical training institutes under the automatic route. India has a large pool of aspiring pilots, and many train abroad before converting their licences with DGCA.

What we would handle for CAE in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA FTO approval support, plus licence-conversion guidance for your graduates
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We run pilot training in Delhi and counsel students through DGCA requirements, so we know what Indian cadets and their families look for.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(74, $q$FlightSafety International$q$, $q$Pilot Training & Simulation$q$, $q$A – Setup$q$, $q$A$q$, $q$FlightSafety International in India: training partnership or your own academy – MEBAA 2026$q$, $q$Dear FlightSafety International Team,

FlightSafety's business aviation type and recurrent training is relevant to India's growing corps of corporate and charter pilots.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of flying training and technical training institutes under the automatic route. India has a large pool of aspiring pilots, and many train abroad before converting their licences with DGCA.

What we would handle for FlightSafety International in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA FTO approval support, plus licence-conversion guidance for your graduates
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We run pilot training in Delhi and counsel students through DGCA requirements, so we know what Indian cadets and their families look for.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(75, $q$L3Harris$q$, $q$Pilot Training & Aviation Simulation$q$, $q$A – Setup$q$, $q$B$q$, $q$L3Harris in India: training partnership or your own academy – MEBAA 2026$q$, $q$Dear L3Harris Team,

L3Harris's flight simulation and training solutions are relevant to India's expanding pilot training needs.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of flying training and technical training institutes under the automatic route. India has a large pool of aspiring pilots, and many train abroad before converting their licences with DGCA.

What we would handle for L3Harris in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA FTO approval support, plus licence-conversion guidance for your graduates
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We run pilot training in Delhi and counsel students through DGCA requirements, so we know what Indian cadets and their families look for.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(76, $q$Oxford Aviation Academy$q$, $q$Pilot Training$q$, $q$A – Setup$q$, $q$B$q$, $q$Oxford Aviation Academy in India: training partnership or your own academy – MEBAA 2026$q$, $q$Dear Oxford Aviation Academy Team,

Oxford Aviation Academy's pilot training is well known among Indian students considering training abroad.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of flying training and technical training institutes under the automatic route. India has a large pool of aspiring pilots, and many train abroad before converting their licences with DGCA.

What we would handle for Oxford Aviation Academy in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA FTO approval support, plus licence-conversion guidance for your graduates
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We run pilot training in Delhi and counsel students through DGCA requirements, so we know what Indian cadets and their families look for.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(77, $q$FTEJerez$q$, $q$Pilot Training$q$, $q$A – Setup$q$, $q$A$q$, $q$FTEJerez in India: training partnership or your own academy – MEBAA 2026$q$, $q$Dear FTEJerez Team,

FTEJerez's airline-focused pilot training in Spain attracts students from many countries, and India is a strong source market.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of flying training and technical training institutes under the automatic route. India has a large pool of aspiring pilots, and many train abroad before converting their licences with DGCA.

What we would handle for FTEJerez in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA FTO approval support, plus licence-conversion guidance for your graduates
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We run pilot training in Delhi and counsel students through DGCA requirements, so we know what Indian cadets and their families look for.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(78, $q$Bartolini Air$q$, $q$Pilot Training$q$, $q$A – Setup$q$, $q$B$q$, $q$Bartolini Air in India: training partnership or your own academy – MEBAA 2026$q$, $q$Dear Bartolini Air Team,

Bartolini Air's pilot training in Poland offers a European, cost-efficient route that appeals to Indian students.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of flying training and technical training institutes under the automatic route. India has a large pool of aspiring pilots, and many train abroad before converting their licences with DGCA.

What we would handle for Bartolini Air in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA FTO approval support, plus licence-conversion guidance for your graduates
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We run pilot training in Delhi and counsel students through DGCA requirements, so we know what Indian cadets and their families look for.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(79, $q$BAA Training$q$, $q$Pilot & Aviation Training$q$, $q$A – Setup$q$, $q$A$q$, $q$BAA Training in India: training partnership or your own academy – MEBAA 2026$q$, $q$Dear BAA Training Team,

BAA Training's ab-initio and type rating programmes match the needs of Indian cadets and airlines.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of flying training and technical training institutes under the automatic route. India has a large pool of aspiring pilots, and many train abroad before converting their licences with DGCA.

What we would handle for BAA Training in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA FTO approval support, plus licence-conversion guidance for your graduates
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We run pilot training in Delhi and counsel students through DGCA requirements, so we know what Indian cadets and their families look for.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(80, $q$Airways Aviation$q$, $q$Pilot Training$q$, $q$A – Setup$q$, $q$A$q$, $q$Airways Aviation in India: training partnership or your own academy – MEBAA 2026$q$, $q$Dear Airways Aviation Team,

Airways Aviation's ab-initio and ATPL theory training suits Indian students looking for an international licence route.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of flying training and technical training institutes under the automatic route. India has a large pool of aspiring pilots, and many train abroad before converting their licences with DGCA.

What we would handle for Airways Aviation in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA FTO approval support, plus licence-conversion guidance for your graduates
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We run pilot training in Delhi and counsel students through DGCA requirements, so we know what Indian cadets and their families look for.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(81, $q$European Flight Academy$q$, $q$Pilot Training$q$, $q$A – Setup$q$, $q$A$q$, $q$European Flight Academy in India: training partnership or your own academy – MEBAA 2026$q$, $q$Dear European Flight Academy Team,

European Flight Academy's airline-standard training is highly regarded among aspiring pilots, including in India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of flying training and technical training institutes under the automatic route. India has a large pool of aspiring pilots, and many train abroad before converting their licences with DGCA.

What we would handle for European Flight Academy in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA FTO approval support, plus licence-conversion guidance for your graduates
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We run pilot training in Delhi and counsel students through DGCA requirements, so we know what Indian cadets and their families look for.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(82, $q$Simtech Aviation$q$, $q$Pilot & Simulator Training$q$, $q$A – Setup$q$, $q$B$q$, $q$Simtech Aviation in India: training partnership or your own academy – MEBAA 2026$q$, $q$Dear Simtech Aviation Team,

Simtech Aviation's pilot and simulator training is relevant to Indian students preparing for airline careers.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. India allows up to 100% foreign ownership of flying training and technical training institutes under the automatic route. India has a large pool of aspiring pilots, and many train abroad before converting their licences with DGCA.

What we would handle for Simtech Aviation in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA FTO approval support, plus licence-conversion guidance for your graduates
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We run pilot training in Delhi and counsel students through DGCA requirements, so we know what Indian cadets and their families look for.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(83, $q$AerCap$q$, $q$Aircraft Leasing & Finance$q$, $q$C – Support$q$, $q$B$q$, $q$AerCap in India: technical, regulatory and setup support – MEBAA 2026$q$, $q$Dear AerCap Team,

AerCap leases aircraft and engines to airlines worldwide, including in India's fast-growing airline market.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian airlines are expanding their fleets, and India is building an aircraft leasing hub at GIFT City. We support lessors on the ground, from technical work to entity setup.

What we would handle for AerCap in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA registration, deregistration and records coordination for leased aircraft, plus inspections and transitions by licensed AMEs
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

Our team has hands-on experience in aircraft maintenance engineering under DGCA, FAA and EASA standards.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(84, $q$Avolon$q$, $q$Aircraft Leasing$q$, $q$C – Support$q$, $q$B$q$, $q$Avolon in India: technical, regulatory and setup support – MEBAA 2026$q$, $q$Dear Avolon Team,

Avolon's leasing portfolio includes aircraft types in high demand with Indian airlines.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian airlines are expanding their fleets, and India is building an aircraft leasing hub at GIFT City. We support lessors on the ground, from technical work to entity setup.

What we would handle for Avolon in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA registration, deregistration and records coordination for leased aircraft, plus inspections and transitions by licensed AMEs
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

Our team has hands-on experience in aircraft maintenance engineering under DGCA, FAA and EASA standards.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(85, $q$SMBC Aviation Capital$q$, $q$Aircraft Leasing$q$, $q$C – Support$q$, $q$B$q$, $q$SMBC Aviation Capital in India: technical, regulatory and setup support – MEBAA 2026$q$, $q$Dear SMBC Aviation Capital Team,

SMBC Aviation Capital's narrow-body focus matches the fleet profile of Indian airlines.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian airlines are expanding their fleets, and India is building an aircraft leasing hub at GIFT City. We support lessors on the ground, from technical work to entity setup.

What we would handle for SMBC Aviation Capital in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA registration, deregistration and records coordination for leased aircraft, plus inspections and transitions by licensed AMEs
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

Our team has hands-on experience in aircraft maintenance engineering under DGCA, FAA and EASA standards.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(86, $q$Air Lease Corporation$q$, $q$Aircraft Leasing$q$, $q$C – Support$q$, $q$B$q$, $q$Air Lease Corporation in India: technical, regulatory and setup support – MEBAA 2026$q$, $q$Dear Air Lease Corporation Team,

Air Lease Corporation's new-technology aircraft portfolio is relevant to Indian airlines expanding their fleets.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian airlines are expanding their fleets, and India is building an aircraft leasing hub at GIFT City. We support lessors on the ground, from technical work to entity setup.

What we would handle for Air Lease Corporation in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA registration, deregistration and records coordination for leased aircraft, plus inspections and transitions by licensed AMEs
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

Our team has hands-on experience in aircraft maintenance engineering under DGCA, FAA and EASA standards.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(87, $q$Carlyle Aviation Partners$q$, $q$Aircraft Leasing & Investment$q$, $q$C – Support$q$, $q$B$q$, $q$Carlyle Aviation Partners in India: technical, regulatory and setup support – MEBAA 2026$q$, $q$Dear Carlyle Aviation Partners Team,

Carlyle Aviation Partners' leasing and investment activity covers aircraft types that Indian operators fly.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian airlines are expanding their fleets, and India is building an aircraft leasing hub at GIFT City. We support lessors on the ground, from technical work to entity setup.

What we would handle for Carlyle Aviation Partners in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA registration, deregistration and records coordination for leased aircraft, plus inspections and transitions by licensed AMEs
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

Our team has hands-on experience in aircraft maintenance engineering under DGCA, FAA and EASA standards.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(88, $q$BOC Aviation$q$, $q$Aircraft Leasing$q$, $q$C – Support$q$, $q$B$q$, $q$BOC Aviation in India: technical, regulatory and setup support – MEBAA 2026$q$, $q$Dear BOC Aviation Team,

BOC Aviation's leasing presence in Asia makes India a natural market for its portfolio.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian airlines are expanding their fleets, and India is building an aircraft leasing hub at GIFT City. We support lessors on the ground, from technical work to entity setup.

What we would handle for BOC Aviation in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA registration, deregistration and records coordination for leased aircraft, plus inspections and transitions by licensed AMEs
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

Our team has hands-on experience in aircraft maintenance engineering under DGCA, FAA and EASA standards.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(89, $q$DAE Capital$q$, $q$Aircraft Leasing & Finance$q$, $q$C – Support$q$, $q$B$q$, $q$DAE Capital in India: technical, regulatory and setup support – MEBAA 2026$q$, $q$Dear DAE Capital Team,

DAE Capital's Dubai base places it close to Indian airlines and to the region's leasing activity.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian airlines are expanding their fleets, and India is building an aircraft leasing hub at GIFT City. We support lessors on the ground, from technical work to entity setup.

What we would handle for DAE Capital in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA registration, deregistration and records coordination for leased aircraft, plus inspections and transitions by licensed AMEs
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

Our team has hands-on experience in aircraft maintenance engineering under DGCA, FAA and EASA standards.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(90, $q$Aviation Capital Group$q$, $q$Aircraft Leasing$q$, $q$C – Support$q$, $q$B$q$, $q$Aviation Capital Group in India: technical, regulatory and setup support – MEBAA 2026$q$, $q$Dear Aviation Capital Group Team,

Aviation Capital Group's narrow-body leasing portfolio suits Indian airlines' growth plans.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian airlines are expanding their fleets, and India is building an aircraft leasing hub at GIFT City. We support lessors on the ground, from technical work to entity setup.

What we would handle for Aviation Capital Group in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA registration, deregistration and records coordination for leased aircraft, plus inspections and transitions by licensed AMEs
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

Our team has hands-on experience in aircraft maintenance engineering under DGCA, FAA and EASA standards.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(91, $q$Willis Towers Watson$q$, $q$Aviation Insurance$q$, $q$C – Support$q$, $q$B$q$, $q$Aviation risk support in India for Willis Towers Watson – MEBAA 2026$q$, $q$Dear Willis Towers Watson Team,

WTW's aviation insurance and risk practice covers airlines, operators and owners whose fleets increasingly include India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Insurers and brokers covering Indian aircraft need trusted local technical expertise for surveys, claims and risk assessment. We can be that partner, and support any India expansion you plan.

What we would handle for Willis Towers Watson in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Technical surveys, condition inspections and claims support by licensed AMEs, with DGCA coordination
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We bring hands-on experience as licensed engineers (DGCA, FAA, EASA) and pilots (DGCA, FAA).

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(92, $q$Marsh$q$, $q$Aviation Insurance & Risk Management$q$, $q$C – Support$q$, $q$B$q$, $q$Aviation risk support in India for Marsh – MEBAA 2026$q$, $q$Dear Marsh Team,

Marsh's aviation and aerospace risk practice serves clients with growing exposure in India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Insurers and brokers covering Indian aircraft need trusted local technical expertise for surveys, claims and risk assessment. We can be that partner, and support any India expansion you plan.

What we would handle for Marsh in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Technical surveys, condition inspections and claims support by licensed AMEs, with DGCA coordination
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We bring hands-on experience as licensed engineers (DGCA, FAA, EASA) and pilots (DGCA, FAA).

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(93, $q$Gallagher$q$, $q$Aviation Insurance Brokerage$q$, $q$C – Support$q$, $q$B$q$, $q$Aviation risk support in India for Gallagher – MEBAA 2026$q$, $q$Dear Gallagher Team,

Gallagher's aviation brokerage serves operators and owners for whom India is a growing market.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Insurers and brokers covering Indian aircraft need trusted local technical expertise for surveys, claims and risk assessment. We can be that partner, and support any India expansion you plan.

What we would handle for Gallagher in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Technical surveys, condition inspections and claims support by licensed AMEs, with DGCA coordination
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We bring hands-on experience as licensed engineers (DGCA, FAA, EASA) and pilots (DGCA, FAA).

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(94, $q$Garmin$q$, $q$Aviation Avionics & Navigation$q$, $q$B – Sell via us$q$, $q$B$q$, $q$Garmin in India: your representation, sales and support partner – MEBAA 2026$q$, $q$Dear Garmin Team,

Garmin's integrated flight decks and navigation products are widely used in training and business aircraft in India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian operators, MROs and flying schools are upgrading their equipment and systems but need local sales, installation and approval support. We can be your India channel, or set up your own entity when you are ready.

What we would handle for Garmin in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA approval coordination for installations, modifications and STCs
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

As pilots and licensed engineers, we understand how your products are used in Indian cockpits and hangars.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(95, $q$Thales$q$, $q$Aviation Electronics & Avionics$q$, $q$B – Sell via us$q$, $q$B$q$, $q$Thales in India: your representation, sales and support partner – MEBAA 2026$q$, $q$Dear Thales Team,

Thales's avionics and aviation electronics are relevant to Indian airlines and operators modernising their fleets.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian operators, MROs and flying schools are upgrading their equipment and systems but need local sales, installation and approval support. We can be your India channel, or set up your own entity when you are ready.

What we would handle for Thales in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA approval coordination for installations, modifications and STCs
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

As pilots and licensed engineers, we understand how your products are used in Indian cockpits and hangars.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(96, $q$Universal Avionics$q$, $q$Avionics Systems$q$, $q$B – Sell via us$q$, $q$B$q$, $q$Universal Avionics in India: your representation, sales and support partner – MEBAA 2026$q$, $q$Dear Universal Avionics Team,

Universal Avionics's flight deck upgrades are a practical option for Indian operators of older aircraft.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian operators, MROs and flying schools are upgrading their equipment and systems but need local sales, installation and approval support. We can be your India channel, or set up your own entity when you are ready.

What we would handle for Universal Avionics in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA approval coordination for installations, modifications and STCs
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

As pilots and licensed engineers, we understand how your products are used in Indian cockpits and hangars.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(97, $q$Avidyne$q$, $q$Avionics & Flight Systems$q$, $q$B – Sell via us$q$, $q$B$q$, $q$Avidyne in India: your representation, sales and support partner – MEBAA 2026$q$, $q$Dear Avidyne Team,

Avidyne's avionics upgrades suit India's growing fleet of training and general aviation aircraft.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian operators, MROs and flying schools are upgrading their equipment and systems but need local sales, installation and approval support. We can be your India channel, or set up your own entity when you are ready.

What we would handle for Avidyne in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA approval coordination for installations, modifications and STCs
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

As pilots and licensed engineers, we understand how your products are used in Indian cockpits and hangars.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(98, $q$Viasat$q$, $q$Aircraft Connectivity & Satellite Communications$q$, $q$B – Sell via us$q$, $q$B$q$, $q$Viasat in India: your representation, sales and support partner – MEBAA 2026$q$, $q$Dear Viasat Team,

Viasat's in-flight connectivity is increasingly expected by Indian business jet owners and their passengers.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian operators, MROs and flying schools are upgrading their equipment and systems but need local sales, installation and approval support. We can be your India channel, or set up your own entity when you are ready.

What we would handle for Viasat in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA approval coordination for installations, modifications and STCs
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

As pilots and licensed engineers, we understand how your products are used in Indian cockpits and hangars.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(99, $q$Satcom Direct$q$, $q$In-flight Connectivity$q$, $q$B – Sell via us$q$, $q$B$q$, $q$Satcom Direct in India: your representation, sales and support partner – MEBAA 2026$q$, $q$Dear Satcom Direct Team,

Satcom Direct's business aviation connectivity is increasingly requested by Indian owners and operators.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian operators, MROs and flying schools are upgrading their equipment and systems but need local sales, installation and approval support. We can be your India channel, or set up your own entity when you are ready.

What we would handle for Satcom Direct in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA approval coordination for installations, modifications and STCs
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

As pilots and licensed engineers, we understand how your products are used in Indian cockpits and hangars.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(100, $q$Jeppesen$q$, $q$Aviation Navigation & Flight Planning$q$, $q$B – Sell via us$q$, $q$B$q$, $q$Jeppesen in India: your representation, sales and support partner – MEBAA 2026$q$, $q$Dear Jeppesen Team,

Jeppesen's charts and navigation data are used every day by pilots and operators in India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian operators, MROs and flying schools are upgrading their equipment and systems but need local sales, installation and approval support. We can be your India channel, or set up your own entity when you are ready.

What we would handle for Jeppesen in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA approval coordination for installations, modifications and STCs
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

As pilots and licensed engineers, we understand how your products are used in Indian cockpits and hangars.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(101, $q$ForeFlight$q$, $q$Pilot Software & Flight Planning$q$, $q$B – Sell via us$q$, $q$B$q$, $q$ForeFlight in India: your representation, sales and support partner – MEBAA 2026$q$, $q$Dear ForeFlight Team,

ForeFlight's pilot apps are gaining users among Indian pilots, operators and flying schools.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian operators, MROs and flying schools are upgrading their equipment and systems but need local sales, installation and approval support. We can be your India channel, or set up your own entity when you are ready.

What we would handle for ForeFlight in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA approval coordination for installations, modifications and STCs
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

As pilots and licensed engineers, we understand how your products are used in Indian cockpits and hangars.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(102, $q$Leon Software$q$, $q$Aviation Operations Software$q$, $q$B – Sell via us$q$, $q$B$q$, $q$Leon Software in India: your representation, sales and support partner – MEBAA 2026$q$, $q$Dear Leon Software Team,

Leon Software's operations platform suits India's growing number of charter (NSOP) operators.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian operators, MROs and flying schools are upgrading their equipment and systems but need local sales, installation and approval support. We can be your India channel, or set up your own entity when you are ready.

What we would handle for Leon Software in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA approval coordination for installations, modifications and STCs
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

As pilots and licensed engineers, we understand how your products are used in Indian cockpits and hangars.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(103, $q$Veryon$q$, $q$Aviation Maintenance Software$q$, $q$B – Sell via us$q$, $q$B$q$, $q$Veryon in India: your representation, sales and support partner – MEBAA 2026$q$, $q$Dear Veryon Team,

Veryon's maintenance software can help Indian operators and MROs digitise their maintenance records.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian operators, MROs and flying schools are upgrading their equipment and systems but need local sales, installation and approval support. We can be your India channel, or set up your own entity when you are ready.

What we would handle for Veryon in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA approval coordination for installations, modifications and STCs
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

As pilots and licensed engineers, we understand how your products are used in Indian cockpits and hangars.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(104, $q$CAMP Systems$q$, $q$Aircraft Maintenance Tracking$q$, $q$B – Sell via us$q$, $q$B$q$, $q$CAMP Systems in India: your representation, sales and support partner – MEBAA 2026$q$, $q$Dear CAMP Systems Team,

CAMP Systems's maintenance tracking is relevant to India's business jet and helicopter operators.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian operators, MROs and flying schools are upgrading their equipment and systems but need local sales, installation and approval support. We can be your India channel, or set up your own entity when you are ready.

What we would handle for CAMP Systems in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA approval coordination for installations, modifications and STCs
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

As pilots and licensed engineers, we understand how your products are used in Indian cockpits and hangars.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(105, $q$FlightLogger$q$, $q$Pilot Training Management Software$q$, $q$B – Sell via us$q$, $q$B$q$, $q$FlightLogger in India: your representation, sales and support partner – MEBAA 2026$q$, $q$Dear FlightLogger Team,

FlightLogger's training management software fits the needs of flying schools, including those in India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian operators, MROs and flying schools are upgrading their equipment and systems but need local sales, installation and approval support. We can be your India channel, or set up your own entity when you are ready.

What we would handle for FlightLogger in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• DGCA approval coordination for installations, modifications and STCs
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

As pilots and licensed engineers, we understand how your products are used in Indian cockpits and hangars.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(106, $q$AEG Fuels$q$, $q$Aviation Fuel Supply$q$, $q$B – Sell via us$q$, $q$B$q$, $q$AEG Fuels and Indian business aviation: partnership opportunity – MEBAA 2026$q$, $q$Dear AEG Fuels Team,

AEG Fuels's fuel supply and trip support serve many operators flying into India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Business aviation movements into and within India are growing, and operators look for reliable fuel and flight-support partners. We can open doors with Indian operators and support your expansion plans.

What we would handle for AEG Fuels in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Regulatory, permit and documentation coordination with Indian authorities
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We work closely with Indian operators as pilots and licensed engineers.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(107, $q$World Fuel Services$q$, $q$Aviation Fuel & Flight Support$q$, $q$B – Sell via us$q$, $q$B$q$, $q$World Fuel Services and Indian business aviation: partnership opportunity – MEBAA 2026$q$, $q$Dear World Fuel Services Team,

World Fuel Services's aviation fuel and flight support network covers many operators flying into India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Business aviation movements into and within India are growing, and operators look for reliable fuel and flight-support partners. We can open doors with Indian operators and support your expansion plans.

What we would handle for World Fuel Services in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Regulatory, permit and documentation coordination with Indian authorities
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We work closely with Indian operators as pilots and licensed engineers.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, $q$World Fuel Services renamed itself World Kinect in 2023; check the contact's current company name.$q$),
(108, $q$Shell Aviation$q$, $q$Aviation Fuel & Energy$q$, $q$B – Sell via us$q$, $q$B$q$, $q$Shell Aviation and Indian business aviation: partnership opportunity – MEBAA 2026$q$, $q$Dear Shell Aviation Team,

Shell Aviation's fuel and sustainable aviation fuel work is relevant to India's growing aviation sector.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Business aviation movements into and within India are growing, and operators look for reliable fuel and flight-support partners. We can open doors with Indian operators and support your expansion plans.

What we would handle for Shell Aviation in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Regulatory, permit and documentation coordination with Indian authorities
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We work closely with Indian operators as pilots and licensed engineers.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(109, $q$Air bp$q$, $q$Aviation Fuel Supply$q$, $q$B – Sell via us$q$, $q$B$q$, $q$Air bp and Indian business aviation: partnership opportunity – MEBAA 2026$q$, $q$Dear Air bp Team,

Air bp's aviation fuel and sustainable fuel solutions are relevant to India's expanding aviation market.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Business aviation movements into and within India are growing, and operators look for reliable fuel and flight-support partners. We can open doors with Indian operators and support your expansion plans.

What we would handle for Air bp in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Regulatory, permit and documentation coordination with Indian authorities
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We work closely with Indian operators as pilots and licensed engineers.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(110, $q$TotalEnergies Aviation$q$, $q$Aviation Fuel Supply$q$, $q$B – Sell via us$q$, $q$B$q$, $q$TotalEnergies Aviation and Indian business aviation: partnership opportunity – MEBAA 2026$q$, $q$Dear TotalEnergies Aviation Team,

TotalEnergies Aviation's fuel and sustainable aviation fuel work is relevant to Indian airlines and business operators.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Business aviation movements into and within India are growing, and operators look for reliable fuel and flight-support partners. We can open doors with Indian operators and support your expansion plans.

What we would handle for TotalEnergies Aviation in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Regulatory, permit and documentation coordination with Indian authorities
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We work closely with Indian operators as pilots and licensed engineers.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(111, $q$ENOC$q$, $q$Aviation Fuel & Energy$q$, $q$B – Sell via us$q$, $q$B$q$, $q$ENOC and Indian business aviation: partnership opportunity – MEBAA 2026$q$, $q$Dear ENOC Team,

ENOC's aviation fuel operations in Dubai serve a very large volume of India-UAE flights.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Business aviation movements into and within India are growing, and operators look for reliable fuel and flight-support partners. We can open doors with Indian operators and support your expansion plans.

What we would handle for ENOC in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Regulatory, permit and documentation coordination with Indian authorities
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We work closely with Indian operators as pilots and licensed engineers.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(112, $q$ExxonMobil Aviation$q$, $q$Aviation Fuel & Lubricants$q$, $q$B – Sell via us$q$, $q$B$q$, $q$ExxonMobil Aviation and Indian business aviation: partnership opportunity – MEBAA 2026$q$, $q$Dear ExxonMobil Aviation Team,

ExxonMobil Aviation's lubricants are used in many engines that Indian operators and MROs maintain.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Business aviation movements into and within India are growing, and operators look for reliable fuel and flight-support partners. We can open doors with Indian operators and support your expansion plans.

What we would handle for ExxonMobil Aviation in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Regulatory, permit and documentation coordination with Indian authorities
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We work closely with Indian operators as pilots and licensed engineers.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(113, $q$Tronair$q$, $q$Ground Support Equipment$q$, $q$B – Sell via us$q$, $q$B$q$, $q$Tronair in India: representation, sales and after-sales support – MEBAA 2026$q$, $q$Dear Tronair Team,

Tronair's ground support equipment is used in hangars and on ramps that Indian MROs and operators are building out.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. New airports, MRO hangars and growing fleets in India are increasing demand for ground support equipment. We can represent you locally, or set up your own entity when you are ready.

What we would handle for Tronair in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Import and customs documentation, commissioning and after-sales coordination
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

Our engineers know ground operations and hangar needs in India first-hand.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(114, $q$TowFLEXX$q$, $q$Aircraft Towing Equipment$q$, $q$B – Sell via us$q$, $q$B$q$, $q$TowFLEXX in India: representation, sales and after-sales support – MEBAA 2026$q$, $q$Dear TowFLEXX Team,

TowFLEXX's compact towing solutions suit India's growing business aviation hangars and FBOs.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. New airports, MRO hangars and growing fleets in India are increasing demand for ground support equipment. We can represent you locally, or set up your own entity when you are ready.

What we would handle for TowFLEXX in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Import and customs documentation, commissioning and after-sales coordination
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

Our engineers know ground operations and hangar needs in India first-hand.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(115, $q$JBT AeroTech$q$, $q$Airport Ground Support Equipment$q$, $q$B – Sell via us$q$, $q$B$q$, $q$JBT AeroTech in India: representation, sales and after-sales support – MEBAA 2026$q$, $q$Dear JBT AeroTech Team,

Your airport ground support equipment is relevant to India's new and expanding airports.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. New airports, MRO hangars and growing fleets in India are increasing demand for ground support equipment. We can represent you locally, or set up your own entity when you are ready.

What we would handle for JBT AeroTech in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Import and customs documentation, commissioning and after-sales coordination
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

Our engineers know ground operations and hangar needs in India first-hand.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, $q$JBT AeroTech was acquired by Oshkosh in 2023 and now operates as Oshkosh AeroTech; this duplicates row 117. Send only one.$q$),
(116, $q$TLD Group$q$, $q$Ground Support Equipment$q$, $q$B – Sell via us$q$, $q$B$q$, $q$TLD Group in India: representation, sales and after-sales support – MEBAA 2026$q$, $q$Dear TLD Group Team,

TLD's ground support equipment is relevant to India's expanding airports and ground handlers.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. New airports, MRO hangars and growing fleets in India are increasing demand for ground support equipment. We can represent you locally, or set up your own entity when you are ready.

What we would handle for TLD Group in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Import and customs documentation, commissioning and after-sales coordination
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

Our engineers know ground operations and hangar needs in India first-hand.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(117, $q$Oshkosh AeroTech$q$, $q$Airport Ground Support Equipment$q$, $q$B – Sell via us$q$, $q$B$q$, $q$Oshkosh AeroTech in India: representation, sales and after-sales support – MEBAA 2026$q$, $q$Dear Oshkosh AeroTech Team,

Oshkosh AeroTech's ground support equipment and gate systems are relevant to India's new and expanding airports.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. New airports, MRO hangars and growing fleets in India are increasing demand for ground support equipment. We can represent you locally, or set up your own entity when you are ready.

What we would handle for Oshkosh AeroTech in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Import and customs documentation, commissioning and after-sales coordination
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

Our engineers know ground operations and hangar needs in India first-hand.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(118, $q$Mallaghan$q$, $q$Airport Ground Support Equipment$q$, $q$B – Sell via us$q$, $q$B$q$, $q$Mallaghan in India: representation, sales and after-sales support – MEBAA 2026$q$, $q$Dear Mallaghan Team,

Mallaghan's ground support equipment fits the needs of India's growing airports and ground handlers.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. New airports, MRO hangars and growing fleets in India are increasing demand for ground support equipment. We can represent you locally, or set up your own entity when you are ready.

What we would handle for Mallaghan in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Import and customs documentation, commissioning and after-sales coordination
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

Our engineers know ground operations and hangar needs in India first-hand.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(119, $q$Weihai Guangtai$q$, $q$Ground Support Equipment$q$, $q$B – Sell via us$q$, $q$B$q$, $q$Weihai Guangtai in India: representation, sales and after-sales support – MEBAA 2026$q$, $q$Dear Weihai Guangtai Team,

Weihai Guangtai's ground support equipment range is relevant to India's growing airports and ground handlers.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. New airports, MRO hangars and growing fleets in India are increasing demand for ground support equipment. We can represent you locally, or set up your own entity when you are ready.

What we would handle for Weihai Guangtai in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Import and customs documentation, commissioning and after-sales coordination
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

Our engineers know ground operations and hangar needs in India first-hand.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(120, $q$Dubai South$q$, $q$Aviation Infrastructure$q$, $q$C – Support$q$, $q$B$q$, $q$Dubai South and India: partnership and business development – MEBAA 2026$q$, $q$Dear Dubai South Team,

Dubai South's aviation district around DWC is a natural hub for India-linked business aviation and logistics.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Air links and business aviation activity between the UAE and India are among the busiest in the region. We can connect you with Indian operators, owners and training organisations.

What we would handle for Dubai South in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Coordination with Indian operators, authorities and stakeholders
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We are an Indian aviation company with hands-on experience in maintenance, flight operations and pilot training.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(121, $q$Abu Dhabi Airports$q$, $q$Airport Infrastructure & Services$q$, $q$C – Support$q$, $q$B$q$, $q$Abu Dhabi Airports and India: partnership and business development – MEBAA 2026$q$, $q$Dear Abu Dhabi Airports Team,

Abu Dhabi Airports handles strong traffic between the UAE and India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Air links and business aviation activity between the UAE and India are among the busiest in the region. We can connect you with Indian operators, owners and training organisations.

What we would handle for Abu Dhabi Airports in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Coordination with Indian operators, authorities and stakeholders
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We are an Indian aviation company with hands-on experience in maintenance, flight operations and pilot training.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(122, $q$Registry of Aruba$q$, $q$Aircraft Registration$q$, $q$C – Support$q$, $q$B$q$, $q$India liaison partner for Registry of Aruba – MEBAA 2026$q$, $q$Dear Registry of Aruba Team,

The Registry of Aruba offers an international registration option of interest to aircraft owners, including in India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian aircraft owners and buyers increasingly look at international registration options and need trusted technical support close to home. We can act as your liaison in India.

What we would handle for Registry of Aruba in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Technical inspections, airworthiness and records support for aircraft based in India
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We have hands-on experience in airworthiness and maintenance engineering under DGCA, FAA and EASA.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(123, $q$Cayman Islands Civil Aviation Authority$q$, $q$Aircraft Registration & Regulation$q$, $q$C – Support$q$, $q$B$q$, $q$India liaison partner for Cayman Islands Civil Aviation Authority – MEBAA 2026$q$, $q$Dear Cayman Islands Civil Aviation Authority Team,

The Cayman Islands aircraft register is well known among private aircraft owners worldwide, including in India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian aircraft owners and buyers increasingly look at international registration options and need trusted technical support close to home. We can act as your liaison in India.

What we would handle for Cayman Islands Civil Aviation Authority in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Technical inspections, airworthiness and records support for aircraft based in India
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We have hands-on experience in airworthiness and maintenance engineering under DGCA, FAA and EASA.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(124, $q$Isle of Man Aircraft Registry$q$, $q$Aircraft Registration$q$, $q$C – Support$q$, $q$B$q$, $q$India liaison partner for Isle of Man Aircraft Registry – MEBAA 2026$q$, $q$Dear Isle of Man Aircraft Registry Team,

The Isle of Man Aircraft Registry is a well-known choice for private and corporate aircraft owners, including Indian buyers.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian aircraft owners and buyers increasingly look at international registration options and need trusted technical support close to home. We can act as your liaison in India.

What we would handle for Isle of Man Aircraft Registry in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Technical inspections, airworthiness and records support for aircraft based in India
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We have hands-on experience in airworthiness and maintenance engineering under DGCA, FAA and EASA.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(125, $q$San Marino Aircraft Registry$q$, $q$Aircraft Registration$q$, $q$C – Support$q$, $q$B$q$, $q$India liaison partner for San Marino Aircraft Registry – MEBAA 2026$q$, $q$Dear San Marino Aircraft Registry Team,

The San Marino Aircraft Registry offers an international registration option of interest to Indian owners.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian aircraft owners and buyers increasingly look at international registration options and need trusted technical support close to home. We can act as your liaison in India.

What we would handle for San Marino Aircraft Registry in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Technical inspections, airworthiness and records support for aircraft based in India
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We have hands-on experience in airworthiness and maintenance engineering under DGCA, FAA and EASA.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(126, $q$Malta Aircraft Registry$q$, $q$Aircraft Registration$q$, $q$C – Support$q$, $q$B$q$, $q$India liaison partner for Malta Aircraft Registry – MEBAA 2026$q$, $q$Dear Malta Aircraft Registry Team,

The Malta Aircraft Registry has grown into a major EU register for business and commercial aircraft.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation runs an India Entry Desk for international aviation companies that want to establish, develop or scale their business in India. We handle the ground work end to end, so your team can focus on customers. Indian aircraft owners and buyers increasingly look at international registration options and need trusted technical support close to home. We can act as your liaison in India.

What we would handle for Malta Aircraft Registry in India:
• Market assessment and introductions to your first Indian customers and partners
• Company setup and all paperwork: incorporation, PAN/GST and tax registrations, import-export code and RBI/FDI filings, with our legal and accounting partners
• Technical inspections, airworthiness and records support for aircraft based in India
• On-ground team: DGCA, FAA and EASA licensed engineers, DGCA and FAA licensed pilots, spare parts sourcing and local representation

We have hands-on experience in airworthiness and maintenance engineering under DGCA, FAA and EASA.

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, NULL),
(127, $q$GCAA UAE$q$, $q$Aviation Regulatory Authority$q$, $q$D – Relationship$q$, $q$B$q$, $q$Aviation cooperation between India and GCAA UAE – MEBAA 2026$q$, $q$Dear GCAA UAE Team,

The GCAA oversees one of the world's most connected aviation markets, with strong links to India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation works with operators, engineers and pilot trainees in India, many of whom fly or train in the UAE. We would value a conversation on cooperation and knowledge exchange.

Areas where we could work together:
• Training and capability programmes for Indian pilots and engineers
• Technical and regulatory knowledge exchange
• Support for Indian operators flying into the UAE

We bring experience as licensed engineers (DGCA, FAA, EASA) and pilots (DGCA, FAA).

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, $q$Regulator: cooperation tone, not a sales pitch. Low fit for a business meeting.$q$),
(128, $q$DCAA Dubai$q$, $q$Aviation Regulatory Authority$q$, $q$D – Relationship$q$, $q$B$q$, $q$Aviation cooperation between India and DCAA Dubai – MEBAA 2026$q$, $q$Dear DCAA Dubai Team,

The Dubai Civil Aviation Authority oversees one of the busiest aviation hubs serving India.

I am Capt. Nitin Rana, Founder & Director of We One Aviation, India. We One Aviation works with operators, engineers and pilot trainees in India, many of whom fly or train in the UAE. We would value a conversation on cooperation and knowledge exchange.

Areas where we could work together:
• Training and capability programmes for Indian pilots and engineers
• Technical and regulatory knowledge exchange
• Support for Indian operators flying into the UAE

We bring experience as licensed engineers (DGCA, FAA, EASA) and pilots (DGCA, FAA).

I will be attending MEBAA Show 2026 at DWC (Dubai Airshow Site), 8–10 December. Could we meet for 15–20 minutes at the show on any of the three days? Please reply with a convenient time, or message me on WhatsApp at +91 70426 66674 and I will come to you.

Warm regards,

Capt. Nitin Rana
Founder & Director
WE ONE AVIATION | India

AME – DGCA | FAA | EASA
Pilot – DGCA | FAA

Mobile / WhatsApp: +91 70426 66674
India$q$, $q$Regulator: cooperation tone, not a sales pitch. Low fit for a business meeting.$q$)
on conflict (list_no) do nothing;

select count(*) as companies_loaded from public.mebaa_companies;
