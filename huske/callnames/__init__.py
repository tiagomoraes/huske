"""Speaker names from the call window (ADR 0015).

While a supported call app holds the microphone (Google Meet in a browser,
Microsoft Teams, Discord), the ``huske-callwatch`` helper reads the app's
window through macOS Accessibility and reports who the app shows in the call
and who it marks as talking (`watcher.py`). Each ``system`` line of a
transcript is then named after the one person the app marked for most of it,
or the only other person in a call of two (`attribution.py`). Anything less
certain stays plain ``system``: a wrong name is worse than none.

The rules are a port of Yogurt's call names (MIT,
https://github.com/frigadehq/yogurt, ``app/src/main/callNames``).
"""

from huske.callnames.attribution import (
    Attribution,
    CallReading,
    attribute_segments,
    clean_name,
    name_for,
    others_in,
    readings_from_wire,
)

__all__ = [
    "Attribution",
    "CallReading",
    "attribute_segments",
    "clean_name",
    "name_for",
    "others_in",
    "readings_from_wire",
]
