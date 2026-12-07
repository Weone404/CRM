# MEBAA (sidebar > Growth > MEBAA, `#/mebaa`)

We One Aviation's MEBAA Show 2026 outreach desk (DWC Dubai, 8–10 Dec 2026): 128 international aviation companies, their
India Entry Desk emails, follow-ups, replies, show meetings and notes. Admin, plus people Admin grants in MEBAA > Settings.

## Screens
- **Overview**: To email, Emailed, Replied, Meetings, Signed (tap a number for the list). On 8–10 Dec (Dubai date): Today at
  MEBAA with Next up. "Looks like a no" banner. Next actions: send priority A, send due follow-ups, add a meeting.
- **Companies**: search, chips (All, Send today = priority A, Setup, Sell via us, Support, Relationship, Missing email, Replied),
  CSV of the visible list. A company sheet: stage (one tap), next step, contact, email (preview, edit, Send now, history),
  notes, meetings, Do not contact.
- **Pipeline**: a column per stage, drag on laptops; stage chips + list on phones.
- **Meetings**: 8 / 9 / 10 Dec / Later, Dubai time. An overlap asks "Book anyway?". A meeting moves the company to Meeting
  (never backwards, never out of Not interested).
- **Follow-ups**: follow-up 1 due 3 days after the first email, follow-up 2 after 10 days (India dates), while the company is
  still at Emailed. Replied or later leaves the list.
- **Settings** (people who can send): mailbox + Check now + test email, sending pace, follow-up texts, contacts CSV import
  (list_no, contact_name, contact_email, contact_phone; preview first), who can open MEBAA (Admin).

## Sending
- From its own HIOX mailbox (SMTP 465, IMAP 993), never partnership@weoneaviation.in (FlightBridge AI). Password in Supabase
  Vault as `crm_mebaa_smtp_password` (last 4 only, also on the Vault page).
- `crm-mebaa` Edge Function: one email per call (`svc_mebaa_claim` → SMTP → `svc_mebaa_finish`). The page loops for bulk,
  with a pause between emails, Pause / Continue, and stops on a login problem or the hourly limit.
- The same email can never go twice (unique index on company + kind while sending or sent). A send interrupted for 10 minutes
  is released and can be retried. `max_per_hour` is enforced on the server.
- Every sent email is copied into the mailbox's Sent folder (IMAP APPEND, found by "Check now"). Follow-ups carry
  In-Reply-To / References, so they thread under the first email.
- Refresh looks for replies (IMAP EXAMINE + BODY.PEEK: nothing is marked as read). A reply moves Emailed to Replied. A reply
  that says "no thanks", "unsubscribe" or "not interested" is only suggested as do-not-contact; a person confirms.

## Weak Wi-Fi at the show
The last board stays on the device. Notes, meetings and stage changes made offline wait on the phone ("waiting to sync") and
are sent on reconnect or Refresh; a stage change that clashes with a newer change on the server is dropped and shown.

## Install
1. Supabase SQL Editor: `159_mebaa.sql`, then `159b_mebaa_seed.sql` (both re-runnable; safe if 159b already ran).
2. `npx -y supabase@latest functions deploy crm-mebaa --use-api --remote=syytqcadmtgowckdnbqh --yes` (JWT verification on).
3. MEBAA > Settings: mailbox address + password, Check now, Send test.
Rollback: `159_mebaa_down.sql`.

## Tests
- `supabase/tests/mebaa/run.sh` (SQL: access, sending rules, replies, meetings, import, re-runs, seed-first upgrade, rollback).
- `deno test supabase/tests/mebaa/mail.deno.ts` (SMTP / IMAP against a fake server, reply wording).
- `supabase/tests/vault/run.sh` (MEBAA group on the Vault page, rollback).
- MB01–MB26 in `supabase/tests/shell/app_checks.mjs` (run with `MEBAA_PG=<db with stub + 159 + 159b>`).
