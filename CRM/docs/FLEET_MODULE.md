# Fleet (sidebar > Growth > Fleet, `#/fleet`)

The charter desk's private view of India's non-scheduled fleet. Internal only: nothing here is shown to customers.

## What it does
- **Map + list** of every aircraft on the DGCA NSOP list (31.10.2026: 142 operators, 471 aircraft). The map is a tilted 3D India drawn on one canvas (no map library, no tiles, no key): flying aircraft float at their altitude with a trail, parked aircraft are grouped per airport with a count.
- **Aircraft card**: where it is, who to call (Call / WhatsApp for mobiles / Email / Copy), "who answers" (desk's direct contact), operator permit validity, recent flights, usual base.
- **Operator confirmed**: Available / Busy / Maintenance + where, from a phone call. Wins over live data for 48 hours.
- **Desk memory**: Called / No answer / Quote (₹, route) / Won / Lost / Note per operator, linked to the lead when opened from one. Partners and wins rank higher in Find aircraft.
- **Find aircraft** (also the gold button on every Book My Charter lead): pickup, destination, passengers, type → ranked list with distance, rough time to reach the pickup, runway / helipad fit.
- **Alerts**: possible empty legs (landed > 150 km from its learned base in the last 18 h), operator permits expiring within 120 days.

## Where the data comes from
| Data | Source | Notes |
| --- | --- | --- |
| Operators, aircraft, permits | DGCA List of Non-Scheduled Operators (PDF) | `156b_fleet_seed.sql`; updates via Settings |
| Live positions | adsb.lol `/v2/point` (free, ODbL) | 10 circles of 250 nm = 97 % of India; ~500 keyless calls/day per IP |
| Airports, helipads, runways | OurAirports (public domain) | 636 places, incl. 7 Char Dham helipads added with approximate positions (`approx = true`) |
| India outline | datameet `india-composite` | official boundary incl. J&K and Ladakh |

Low helicopters in the hills are often out of receiver range: that is what "Operator confirmed" is for.

## How it runs
- `pg_cron` `crm-fleet-sweep` every 10 min → Edge Function `crm-fleet` → `svc_fleet_plan` decides if a sweep is due (active hours, every N minutes, daily call budget) → adsb.lol → `svc_fleet_ingest` (VT- only).
- Takeoff/landing become rows in `fleet_flight`; an aircraft that goes quiet near an airport has landed there, elsewhere it is "out of coverage" (`svc_fleet_settle`).
- `crm-fleet-homes` nightly 02:30 IST: usual base = where it spent most nights (≥ 8 h stays, 120 days). Until learned: main airport of the operator's city.
- Defaults: 05:30–23:30 IST, every 30 min, 400 calls/day. Change in Fleet > Settings.

## Setup (one time)
1. SQL Editor: run `backend/migrations/156_fleet.sql`, then `156b_fleet_seed.sql`.
2. Deploy (it checks the caller itself: cron token or a Fleet user): `npx -y supabase@latest functions deploy crm-fleet --no-verify-jwt --use-api --remote=syytqcadmtgowckdnbqh --yes`
3. Admin opens Fleet > Settings > "Check all of India now" once, and grants staff in "Who can open Fleet".
4. Optional: email adsb.lol that the CRM uses the API for a small internal desk tool (their docs ask production users to get in touch). A key from feeding a receiver goes in Settings.

## Monthly DGCA list update
`python3 tools/fleet/dgca_list.py NSOP.pdf 2026-10-31 > nsop.json` → Fleet > Settings > Update the DGCA list → choose the file → check the preview → Update. Notes, statuses and history are kept; aircraft that left the list are marked, not deleted.

## Office receiver (later)
A Raspberry Pi + 1090 MHz dongle running readsb, feeding adsb.lol, improves NCR coverage and gives an adsb.lol key. Put the key (and, if wanted, the receiver's own `/v2`-compatible address) in Settings; no code change.

## Tests and rollback
- `supabase/tests/fleet/run.sh` (local Postgres): 44 checks: seed, access, places, tracking, settle, bases, empty legs, matching, desk memory, list update, rollback.
- Rollback: `156_fleet_down.sql` removes only Fleet.
