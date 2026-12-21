-- 190 FlightBridge Inbox: remember which replies were opened and which are done (Inbox badge = replies not opened yet).
-- Safe to run more than once.
ALTER TABLE flightbridge.email_message ADD COLUMN IF NOT EXISTS seen_at timestamptz;
ALTER TABLE flightbridge.email_message ADD COLUMN IF NOT EXISTS seen_by uuid;
ALTER TABLE flightbridge.email_message ADD COLUMN IF NOT EXISTS done_at timestamptz;
ALTER TABLE flightbridge.email_message ADD COLUMN IF NOT EXISTS done_by uuid;
CREATE INDEX IF NOT EXISTS email_message_inbound_new_idx ON flightbridge.email_message (occurred_at DESC)
  WHERE direction = 'inbound' AND seen_at IS NULL;
