# Fleet (sidebar > Growth > Fleet, `#/fleet`)

The charter desk's private view of India's non-scheduled fleet. Internal only: nothing here is shown to customers.

## What it does
- **Map + list** of every aircraft on the DGCA NSOP list (31.10.2026: 142 operators, 471 aircraft). The map is a tilted 3D India drawn on one canvas (no map library, no tiles, no key): flying aircraft float at their altitude with a trail, parked aircraft are grouped per airport with a count.
- **Aircraft card**: where it is, who to call (Call / WhatsApp for mobiles / Email / Copy), "who answers" (desk's direct contact), operator permit validity, recent flights, usual base.
- **Operator confirmed**: Available / Busy / Maintenance + where, from a phone call. Wins over live data for 48 hours.
- **Desk memory**: Called / No answer / Quote (₹, route) / Won / Lost / Note per operator, linked to the lead when opened from one. Partners and wins rank higher in Find aircraft.
- **Find aircraft** (also the gold button on every Book My Charter lead): pickup, destination, passengers, type → ranked list with distance, rough time to reach the pickup, runway / helipad fit.
- **Alerts**: possible empty legs (landed > 150 km from its learned base in the last 18 h), operator permits expiring within 120 days.

## Finding aircraft fast
- **Smart search**: “6 seats jet near Delhi”, “twin heli dehradun”, “heavy jets mumbai”, a registration or an operator. Understood while typing; Enter keeps it as filters.
- **Filters** (one button; side panel on laptops, bottom sheet on phones), every option with its count:
  - Location: Region > City (metros grouped: Delhi NCR, Mumbai, …) > Area (the airfield), meaning *Now (best known)*, *Usual base* or *Operator office*
  - Near a place: any city/airport/helipad + 100/300/500/1000 km (gold ring on the map)
  - Category > size: Jets (Light, Midsize, Super-mid, Heavy, VIP airliner), Helicopters (Single, Twin), Turboprop, Piston, cargo & special
  - Seats 1–4 / 5–8 / 9–13 / 14+, status, seen today / this week, confirmed / said available, partners only, permit valid
  - Sort: best first, nearest, last seen, most seats, partners first, most wins
- **Saved views**: Ready near Delhi, Char Dham helicopters, Heavy jets, Twin-engine helicopters, Empty legs, Flying now, plus your own (+ Save view).
- Active filters show as removable chips; the map, list, counts and views always use the same filters; the last filters are remembered on that device.

## Working a charter enquiry

- **Find aircraft** (also from a charter lead or the Home brief) shows a **Trip check**: direct distance, typical flying time per type, sunrise/sunset at the destination (helicopters fly in daylight), METAR weather at both airports (aviationweather.gov, cached 30 min) and **Similar trips quoted**: the middle range of the desk's own logged quotes for the same type/size and a distance within ±35% over the last 18 months. Times use typical cruise speed + 15 min; a "May need a fuel stop" tag appears past 85% of typical range. All of it is a guide; the operator gives the real figures.
- Tick up to 5 results, then **Ask operators** (WhatsApp with the trip pre-filled, or Call when the operator has no mobile; every tap, "No answer" and quote is logged to the operator and the lead) or **Customer shortlist** (Option 1/2/3 with type, size, seats, flying time and your price; no registration, no operator; Copy, WhatsApp or PDF).
- The lead shows **Aircraft for this trip**: shortlisted, asked, quoted (with amount), won. "Booked this one" marks the winner. A later call never moves a pick backwards.
- Tap the operator name on any aircraft for the **operator page**: permit, contacts, every aircraft, history, answer rate, win rate and middle quote.

## Empty legs

"Possible empty leg" alerts (aircraft parked 150+ km from its learned base) and the **Offers** button. An offer goes Draft (desk only) → Operator confirmed → Published → Sold / Cancelled, and ends after its last date. Publishing is refused before the operator confirms. `api_public_empty_legs()` (callable without login) returns published offers only, without registration or operator, for bookmycharter.in later.

## Home brief and data checks

- Home shows a **Fleet brief** to Fleet users: open charter enquiries (last 14 days, not closed) with how many aircraft are near each pickup, empty legs, offers waiting, permits ending within 30 days, and whether the 5:30 am check worked.
- Settings > **Data checks**: operators with no mobile (WhatsApp impossible; tap to add one), numbers shared by several operators, aircraft that changed operator, helipads with a guessed position (managers paste the exact position).
- Aircraft not seen for 60+ days (counted from when tracking started) and with no desk update are tagged **Possibly inactive** and ranked lower.
- If the 5:30 am check fails, it retries once at 6:30 am.
- The board is kept on the device, so Fleet opens instantly and refreshes once in the background.

## Areas, Char Dham, callbacks, route memory

- **Any area or town** (Kamla Nagar, Andheri, Phata) works in Filters > Near a place and in Find aircraft. Airports and helipads come from our list; areas and towns come from GeoNames (CC BY 4.0, credit GeoNames), loaded once into `fleet_area` and searched inside the database (no outside service at run time). Load or update it: `python3 CRM/tools/fleet/geonames_areas.py` on a computer with internet, then Supabase > Table Editor > fleet_area > Import data from CSV, every file it writes (truncate first when updating). Search ignores accents and spaces ("kamla nagar" finds Kamlānagar) and hides abandoned places; the script keeps towns, district seats, city sections, every place within ~25 km of a city (neighbourhoods like Andheri) and every place in the hill states. A picked area shows its nearest main airport (a smaller strip only if it is over 100 km closer) and helipad within 60 km; Find flies from that airport, or the helipad when only helicopters are asked or there is no airport within 100 km. Radius now starts at 25 km.
- **Always fresh**: every filter or view change re-reads the board from the database (at most once per 15 s). Choosing a "near" place, picking a pickup in Find, or opening Find from a lead / the Home brief checks live positions around that place by itself (1 call of the daily budget, at most once per 30 minutes per area on that device), and Find says what happened.
- **Char Dham**: the "Char Dham helicopters" view shows today's sunrise/sunset at Kedarnath, one-tap helipads (Sahastradhara, Phata, Guptkashi, Kedarnath, Badrinath, Kharsali, Harsil, Gauchar; BMC-* positions are approximate until fixed in Data checks) and Find Dehradun → Kedarnath.
- **Utilisation**: flights seen in the last 30 days on each list row, in Find results, and sorts "Busiest" / "Least flown". Counts only what receivers saw.
- **Callback reminders**: "Remind me to call back" on any aircraft (in 1 hour, 6 pm, tomorrow 10 am, or a time) and "Call back…" in Ask operators. Due ones show at the top of Fleet and in the Home brief with Call / WhatsApp / Done.
- **This route before**: in Find, earlier quotes and wins on the same route (either direction, 18 months).
- **CSV** of whatever the list shows (opens in Excel), and shortcuts: `/` search, `F` Find aircraft, `R` Refresh (not while typing or with a window open).

## Where the data comes from
| Data | Source | Notes |
| --- | --- | --- |
| Operators, aircraft, permits | DGCA List of Non-Scheduled Operators (PDF) | `156b_fleet_seed.sql`; updates via Settings |
| Live positions | adsb.lol `/v2/point` (free, ODbL) | 10 circles of 250 nm = 97 % of India; ~500 keyless calls/day per IP |
| Airports, helipads, runways | OurAirports (public domain) | 636 places, incl. 7 Char Dham helipads added with approximate positions (`approx = true`) |
| India outline | datameet `india-composite` | official boundary incl. J&K and Ladakh |

Low helicopters in the hills are often out of receiver range: that is what "Operator confirmed" is for.

## How it runs
- One `pg_cron` job, `crm-fleet-sweep`, once a day at 05:30 IST → Edge Function `crm-fleet` → adsb.lol (10 calls) → `svc_fleet_ingest` (VT- only). The **Refresh** button on the Fleet page runs the same check on demand. The browser does not poll: the page loads once when opened.
- Free-tier footprint: 1 Edge Function call + 1 cron run a day (plus each Refresh), ~10 small database writes per check, no background traffic.
- Takeoff/landing become rows in `fleet_flight`; an aircraft that goes quiet near an airport has landed there, elsewhere it is "out of coverage" (`svc_fleet_settle`).
- After each full check: usual base = where it spent most nights (≥ 8 h stays, 120 days). Until learned: main airport of the operator's city.
- Default cap: 100 calls a day (morning check + 9 Refresh presses). Change in Fleet > Settings.

## Setup (one time)
1. SQL Editor: run `backend/migrations/156_fleet.sql`, then `156b_fleet_seed.sql`.
2. Deploy (it checks the caller itself: cron token or a Fleet user): `npx -y supabase@latest functions deploy crm-fleet --no-verify-jwt --use-api --remote=syytqcadmtgowckdnbqh --yes`
3. Admin opens Fleet and presses Refresh once, and grants staff in "Who can open Fleet".
4. Optional: email adsb.lol that the CRM uses the API for a small internal desk tool (their docs ask production users to get in touch). A key from feeding a receiver goes in Settings.

## Monthly DGCA list update
`python3 tools/fleet/dgca_list.py NSOP.pdf 2026-10-31 > nsop.json` → Fleet > Settings > Update the DGCA list → choose the file → check the preview → Update. Notes, statuses and history are kept; aircraft that left the list are marked, not deleted.

## Office receiver (later)
A Raspberry Pi + 1090 MHz dongle running readsb, feeding adsb.lol, improves NCR coverage and gives an adsb.lol key. Put the key (and, if wanted, the receiver's own `/v2`-compatible address) in Settings; no code change.

## Tests and rollback
- `supabase/tests/fleet/run.sh` (local Postgres): 88 checks: seed, access, places, tracking, settle, bases, empty legs, matching, desk memory, lead picks, quote memory, brief, offers and the public list, retry, inactive, data checks, weather cache, nearest airport for an area, callbacks, route memory, utilisation, area search, list update, rollback. Browser flows cover Find → Ask → Shortlist, operator page, offers, data checks and the Home brief on desktop and phone.
- Rollback: `156_fleet_down.sql` removes only Fleet.
