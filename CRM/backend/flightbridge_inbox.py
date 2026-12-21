"""Plain-language helpers for the FlightBridge Inbox (no database access; unit-tested in tests/test_flightbridge_inbox.py).

Turns raw inbound email + AI classification into what a person needs to see:
which box it belongs in, simple tags, the school's own words without the quoted history, a one-line summary,
and, for emails that never arrived, which address failed and why in plain words.
"""
import re
from typing import Optional

BOXES = ("replies", "auto", "bounces")

# intent / signal -> simple tag
LABELS = {
    "positive_interest": "Interested",
    "meeting_request": "Wants a meeting",
    "student_volume": "Asks about student numbers",
    "commercial_terms": "Asks about price or terms",
    "regulatory_question": "Asks about rules or licences",
    "profile_request": "Wants more details",
    "not_interested": "Not interested",
    "negative": "Not interested",
    "unsubscribe": "Asked to stop emails",
    "acknowledgement": "Said thanks",
    "auto_reply": "Out of office",
    "email_delivery_issue": "Not delivered",
}
# one-line summary per main intent
SUMMARY = {
    "positive_interest": "They're interested in working with you.",
    "meeting_request": "They'd like to set up a call or meeting.",
    "student_volume": "They want to know how many students you could send.",
    "commercial_terms": "They're asking about price, fees or partnership terms.",
    "regulatory_question": "They're asking about licences, approvals or rules.",
    "profile_request": "They want more details about We One Aviation.",
    "not_interested": "They're not interested right now.",
    "negative": "They're not interested right now.",
    "unsubscribe": "They asked not to be emailed again.",
    "acknowledgement": "They said thanks and received your email.",
}
TAG_ORDER = ["positive_interest", "meeting_request", "student_volume", "commercial_terms", "regulatory_question",
             "profile_request", "not_interested", "negative", "unsubscribe", "acknowledgement"]


def box_of(is_bounce: bool, is_auto_reply: bool) -> str:
    if is_bounce:
        return "bounces"
    if is_auto_reply:
        return "auto"
    return "replies"


def tags(intent: Optional[str], signals, is_unsubscribe: bool = False, limit: int = 3, box: str = "replies") -> list:
    """Simple tags, main intent first, then the other signals in a fixed order; never more than `limit`."""
    if box == "auto":
        return ["Automatic reply"]
    if box == "bounces":
        return ["Not delivered"]
    keys = []
    if is_unsubscribe:
        keys.append("unsubscribe")
    if intent:
        keys.append(intent)
    sig = signals if isinstance(signals, (list, tuple)) else []
    for k in TAG_ORDER:
        if k in sig:
            keys.append(k)
    out = []
    for k in keys:
        lab = LABELS.get(k)
        if lab and lab not in out and k not in ("auto_reply", "email_delivery_issue"):
            out.append(lab)
    if "Interested" in out and len(out) > 1 and out[0] != "Interested":
        out.remove("Interested")
        out.insert(1, "Interested")
    return out[:limit] or ["Reply"]


_QUOTE_START = re.compile(
    r"^(on .{3,200}wrote:?\s*$|-{2,}\s*original message\s*-{2,}|_{5,}\s*$|from:\s.+|sent from my \w+|"
    r"\[cid:|>)", re.I)


def own_words(body: Optional[str], limit: int = 4000) -> str:
    """The sender's own text: stops at the quoted earlier email ("On ... wrote:", "> ...", "From: ..." headers)."""
    if not body:
        return ""
    lines = body.replace("\r\n", "\n").replace("\r", "\n").split("\n")
    kept = []
    for i, line in enumerate(lines):
        s = line.strip()
        # "On Mon, 10 Nov ... at 10:00, X <x@y>" often wraps before "wrote:"
        nxt = lines[i + 1].strip() if i + 1 < len(lines) else ""
        if _QUOTE_START.match(s) or (s.lower().startswith("on ") and nxt.lower().endswith("wrote:")):
            if kept:
                break
            continue
        kept.append(line.rstrip())
    text = "\n".join(kept).strip()
    text = re.sub(r"\n{3,}", "\n\n", text)
    return text[:limit]


def snippet(text: str, n: int = 160) -> str:
    one = re.sub(r"\s+", " ", text or "").strip()
    # skip a bare greeting like "Hi Nitin," at the start
    one = re.sub(r"^(hi|hello|hey|dear|greetings|good (morning|afternoon|evening))\b[^,!:\n]{0,60}[,!:]+\s*", "", one, flags=re.I)
    return one if len(one) <= n else one[: n - 1].rsplit(" ", 1)[0] + "…"


def good_questions(questions) -> list:
    """Real questions only (drops fragments like 'com/ymo-jyjx-snb?' from links)."""
    out = []
    for q in questions if isinstance(questions, (list, tuple)) else []:
        q = re.sub(r"\s+", " ", str(q)).strip()
        if "/" in q or len(re.findall(r"[A-Za-z]{2,}", q)) < 4 or len(q) > 300:
            continue
        if q not in out:
            out.append(q)
    return out[:3]


def in_short(intent: Optional[str], signals, is_unsubscribe: bool = False, box: str = "replies") -> str:
    if box == "auto":
        return "An automatic reply: their mailbox received your email."
    if is_unsubscribe:
        return SUMMARY["unsubscribe"]
    sig = signals if isinstance(signals, (list, tuple)) else []
    first = SUMMARY.get(intent or "")
    extra = []
    if intent != "positive_interest" and "positive_interest" in sig:
        extra.append("They sound interested.")
    if first is None:
        for k in TAG_ORDER:
            if k in sig and k in SUMMARY:
                first = SUMMARY[k]
                break
    return " ".join(([first] if first else ["They replied to your email."]) + extra)


_EMAIL = re.compile(r"[A-Za-z0-9._%+'-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}")
_REASONS = [
    (r"retry timeout exceeded|timed out|connection refused|could not connect|host .* not found|no route|unrouteable|domain .* not found|dns",
     "their mail server could not be reached"),
    (r"user unknown|no such user|does not exist|address not found|unknown user|recipient .* rejected|invalid recipient|5\.1\.1|mailbox unavailable|not found",
     "this email address does not exist any more"),
    (r"mailbox full|over quota|quota exceeded|5\.2\.2|insufficient storage",
     "their mailbox is full"),
    (r"blocked|spam|blacklist|denied|policy|5\.7\.",
     "their mail server refused it"),
]


def bounce_details(body: Optional[str], own_addresses=()) -> dict:
    """Which address failed and why, in plain words."""
    text = body or ""
    low = text.lower()
    failed = None
    m = re.search(r"(failed|could not be delivered|undeliverable|delivery to the following)[^\n]*\n(.{0,800})", text, re.I | re.S)
    scope = m.group(2) if m else text
    own = {a.lower() for a in own_addresses if a}
    for e in _EMAIL.findall(scope):
        e2 = e.strip(".").lower()
        if e2 in own or e2.startswith(("mailer-daemon@", "postmaster@")):
            continue
        failed = e2
        break
    reason = "it could not be delivered"
    for pat, plain in _REASONS:
        if re.search(pat, low):
            reason = plain
            break
    return {"address": failed, "reason": reason}
