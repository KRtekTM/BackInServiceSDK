"""A message for the light panel of the covered fountain on náměstí Svobody (brno_note.lua).

Who hands in a little bell there writes one and picks how the big egg shines and the
colour of the words. The last message holds for the whole room and whoever comes later
gets it too. One without a text changes only the look, the words stay.
"""

from __future__ import annotations

import unicodedata
from typing import Any

from .notices import clean_text

MAX_LETTERS = 13
# Between two messages of one player.
GAP_S = 5.0
# The first one is the usual one; the same are in brno_egg.lua.
LOOKS = ("stripes", "white", "red", "off")
INKS = ("red", "white")
# What varle.png can show; the same letters are in brno_note.lua.
LETTERS = frozenset(
    " !\"#$%&'()*+,-./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\]^_`abcdefghijklmnopqrstuvwxyz{|}~"
    "ÁČĎÉĚÍŇÓŘŠŤÚŮÝŽáčďéěíňóřšťúůýžÄÖÜäöüßĽĹŔľĺŕÔô€°§–„“…"
)


def _letter(char: str) -> str:
    if char in LETTERS:
        return char
    # An unknown accent is left out, a letter of another writing becomes a question mark.
    plain = unicodedata.normalize("NFKD", char)[:1]
    return plain if plain in LETTERS else "?"


def note_text(value: Any) -> str | None:
    """What can run over the panel, or None. A longer text is refused, not cut."""
    if not isinstance(value, str) or len(value) > 200:
        return None
    text = "".join(_letter(char) for char in clean_text(unicodedata.normalize("NFC", value)))
    return text if 0 < len(text) <= MAX_LETTERS else None


def note(value: Any) -> dict[str, Any] | None:
    """A message as the game tells it; ``id`` grows with every new one."""
    if not isinstance(value, dict):
        return None
    look, ink, number = value.get("look"), value.get("ink"), value.get("id")
    text = "" if value.get("text") == "" and look in LOOKS else note_text(value.get("text"))
    if text is None or type(number) is not int or not 0 < number < 2**53:
        return None
    # An older SDK says nothing about the look, a newer one may know others.
    return {"id": number, "text": text, "look": look if look in LOOKS else LOOKS[0], "ink": ink if ink in INKS else INKS[0]}


def received(value: Any) -> dict[str, Any] | None:
    """The message of a room as a relay sent it."""
    state = note(value)
    if state is None or not isinstance(value.get("by"), str) or not isinstance(value.get("name"), str):
        return None
    return {**state, "by": value["by"][:128], "name": clean_text(value["name"])}


class Panel:
    """The message of the room, on the side of the relay. The caller holds the lock."""

    def __init__(self) -> None:
        self.state: dict[str, Any] | None = None
        self._next: dict[str, float] = {}

    def write(self, player_id: str, name: str, value: Any, now: float, allowed: bool) -> bool:
        """Whether the message counts. ``allowed`` says that players may write to each other here."""
        said = note(value)
        self._next = {who: until for who, until in self._next.items() if until > now}
        if said is None or not allowed or player_id in self._next:
            return False
        self._next[player_id] = now + GAP_S
        # Every message has its own number, or the games would not notice the new one.
        number = max(said["id"], self.state["id"] + 1) if self.state else said["id"]
        text = said["text"] or (self.state["text"] if self.state else "")
        self.state = {**said, "id": number, "text": text, "by": player_id, "name": name}
        return True
