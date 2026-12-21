"""Unit tests for the plain-language Inbox helpers (no database needed)."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from flightbridge_inbox import bounce_details, box_of, good_questions, in_short, own_words, snippet, tags  # noqa: E402


def test_boxes():
    assert box_of(True, False) == "bounces"
    assert box_of(True, True) == "bounces"
    assert box_of(False, True) == "auto"
    assert box_of(False, False) == "replies"


def test_tags_plain_and_capped():
    t = tags("student_volume", ["student_volume", "regulatory_question", "meeting_request", "profile_request", "positive_interest", "acknowledgement"])
    assert t[0] == "Asks about student numbers" and "Interested" in t and len(t) == 3
    assert tags(None, None) == ["Reply"]
    assert tags("positive_interest", ["positive_interest"]) == ["Interested"]
    assert tags("auto_reply", []) == ["Reply"]
    assert tags(None, [], is_unsubscribe=True) == ["Asked to stop emails"]
    for t in tags("meeting_request", ["meeting_request", "commercial_terms"]):
        assert t.upper() != t  # no shouting codes like GREEN/AMBER


def test_own_words_cuts_quoted_history():
    body = "Hi Capt. Rana,\n\nThanks for reaching out. How many students?\n\nBest,\nJohn\n\nOn Mon, 10 Nov 2026 at 10:00, Nitin <n@weone.in> wrote:\n> Dear team\n> We are..."
    w = own_words(body)
    assert "How many students?" in w and "Dear team" not in w and "wrote" not in w
    wrapped = "Sure, let's talk.\n\nOn Tue, Nov 18, 2026 at 9:12 AM Capt. Nitin Rana <info@weoneaviation.in>\nwrote:\n> hello"
    assert own_words(wrapped) == "Sure, let's talk."
    outlook = "Yes please send details.\n\n-----Original Message-----\nFrom: x"
    assert own_words(outlook) == "Yes please send details."
    assert own_words(None) == ""


def test_snippet_skips_greeting_and_shortens():
    assert snippet("Hello Nitin, we would love to work with you.") == "we would love to work with you."
    assert snippet("Dear Capt. Nitin Rana,\n\nWe are a helicopter school.") == "We are a helicopter school."
    assert snippet("Hello Captain Nitin Rana! I would love to help.") == "I would love to help."
    assert snippet("Thanks for the note, see you soon.") == "Thanks for the note, see you soon."
    s = snippet("word " * 100, 50)
    assert len(s) <= 50 and s.endswith("…")


def test_good_questions_drops_link_fragments():
    q = ["com/ymo-jyjx-snb?", "meet/abc?", "Could you also share approximately how many students would be interested?"]
    assert good_questions(q) == ["Could you also share approximately how many students would be interested?"]
    assert good_questions(None) == []


def test_in_short():
    assert in_short("student_volume", ["positive_interest"]) == "They want to know how many students you could send. They sound interested."
    assert in_short(None, []) == "They replied to your email."
    assert in_short(None, [], box="auto").startswith("An automatic reply")
    assert tags(None, [], box="auto") == ["Automatic reply"] and tags("x", [], box="bounces") == ["Not delivered"]
    assert in_short("meeting_request", [], is_unsubscribe=True) == "They asked not to be emailed again."


def test_bounce_details_exim_timeout():
    body = ("This message was created automatically by mail delivery software.\n\nA message that you sent could not be delivered to one or more of its\n"
            "recipients. This is a permanent error. The following address(es) failed:\n\n  info@alphaflightacademy.com\n"
            "    host alphaflightacademy.com [104.21.91.66]\n    retry timeout exceeded\n")
    assert bounce_details(body) == {"address": "info@alphaflightacademy.com", "reason": "their mail server could not be reached"}


def test_bounce_details_unknown_user_and_own_address_skipped():
    body = "Delivery to the following recipient failed permanently:\n\n     ops@flyschool.example\n\n550 5.1.1 The email account that you tried to reach does not exist.\nFrom: info@weoneaviation.in"
    d = bounce_details(body, own_addresses=["info@weoneaviation.in"])
    assert d == {"address": "ops@flyschool.example", "reason": "this email address does not exist any more"}
    assert bounce_details("")["reason"] == "it could not be delivered"
