"""The chat over the radio of the cab and the hand-held one.

The game shows the prepared messages this module words and reports what its
player sent. The relay passes it on to everybody in the room, on foot too, and
remembers what only the administrator of the relay can fulfil.
"""

from __future__ import annotations

from collections import deque
from functools import lru_cache
from pathlib import Path
from typing import Any

from .model import TelemetrySnapshot
from .notices import STATION_CM, clean_text, station_at
from .sounds import recording

LIGHTS, GRAFFITI = "tunnel_lights", "graffiti"
# Two messages of one player closer than this: the later one is thrown away.
# The game itself makes the player wait a little longer.
SEND_GAP_S = 2.0
REQUEST_S = 600.0
# What the hand-held radio can do with the tunnels, in the words of its menu.
LIGHTS_ACTIONS = {True: "Rozsvítit světla v tunelech", False: "Zhasnout světla v tunelech"}
SENT = 4
HANDSET_DIR = Path(__file__).with_name("static") / "handset"
VOICES_DIR = Path(__file__).with_name("static") / "radio"


def handset_pictures() -> dict[str, str]:
    """What the game dresses the hand-held radio in."""
    return {key: (HANDSET_DIR / name).resolve().as_posix() for key, name in (
        ("base", "handset.png"), ("normal", "handset_normal.png"), ("orm", "handset_orm.png"), ("screen", "screen.png"))}


# Every prepared message and its recording in static/radio. The recordings say
# exactly this, so a changed text needs a new one.
MESSAGES = {
    "lights_on": "Prosím o rozsvícení světel v tunelech.",
    "lights_off": "Prosím o zhasnutí světel v tunelech.",
    "graffiti": "Prosím o umytí graffiti.",
    "fireworks": "Přijďte na ohňostroj do depa Hostivař!",
    "ride": "Kdo se chce svézt, ať nastoupí, za chvíli odjíždím.",
    "ahead": "Stojím na trati, jeďte za mnou opatrně.",
    "clear": "Uvolněte prosím kolej, potřebuju projet.",
    "thanks": "Díky a šťastnou cestu!",
}
STATIONS = {
    "Skalka": "skalka", "Strašnická": "strasnicka", "Želivského": "zelivskeho", "Flora": "flora",
    "Jiřího z Poděbrad": "jiriho_z_podebrad", "Náměstí Míru": "namesti_miru", "Muzeum": "muzeum", "Můstek": "mustek",
    "Staroměstská": "staromestska", "Malostranská": "malostranska", "Hradčanská": "hradcanska", "Dejvická": "dejvicka",
}


def _waiting_at(station: str) -> str:
    return f"Čekám ve stanici {station}."


def presets(lit: bool, station: str | None) -> list[str]:
    """The prepared messages in the order of their numbers; "" cannot be sent now."""
    names = ["lights_off" if lit else "lights_on", "graffiti", "fireworks", None, "ride", "ahead", "clear", "thanks"]
    return [MESSAGES[name] if name else _waiting_at(station) if station else "" for name in names]


@lru_cache(maxsize=1)
def voices() -> dict[str, dict[str, object]]:
    """The recordings by the text they say. The game knows a sound by its length."""
    files = {text: name for name, text in MESSAGES.items()}
    files.update({_waiting_at(station): f"station_{name}" for station, name in STATIONS.items()})
    found = ((text, recording(VOICES_DIR / f"{name}.wav")) for text, name in files.items())
    return {text: spec for text, spec in found if spec}


# Which of them the administrator of the relay can fulfil, by number.
REQUESTS = {1: LIGHTS, 2: GRAFFITI}


def station_of(snapshot: TelemetrySnapshot) -> str | None:
    """The station the player walks in, or the one the driven train is in."""
    avatar = snapshot.player_avatar
    on_foot = avatar is not None and avatar.mode == "onfoot"
    point = avatar.position if on_foot else snapshot.train.render_position
    if not on_foot and (point.x is None or point.y is None):
        point = snapshot.train.world_position
    if point.x is None or point.y is None:
        return None
    nearest = station_at(point.x, point.y)
    return nearest[0] if nearest and nearest[1] <= STATION_CM else None


class RadioWatcher:
    """Finds what the player has said into the radio since the previous snapshot."""

    def __init__(self) -> None:
        self._last: int | None = None

    def update(self, snapshot: TelemetrySnapshot) -> list[dict[str, Any]]:
        if not snapshot.connected:
            return []
        said = [item for item in snapshot.radio if type(item.get("id")) is int]
        known = self._last
        self._last = max([item["id"] for item in said] + [known or 0])
        if known is None:
            return []  # said before this session began
        return [{"action": item["action"], "on": item.get("on")} if "action" in item
                else {"text": item.get("text"), "preset": item.get("preset")} for item in said if item["id"] > known]


class RadioLog:
    """The latest messages, numbered for the game, which shows each one once."""

    def __init__(self) -> None:
        self._items: deque[dict[str, Any]] = deque(maxlen=SENT)
        self._last_id = 0

    def add(self, message: dict[str, Any], own_id: str | None, wall_ms: int) -> None:
        text, name = clean_text(message.get("text")), clean_text(message.get("name"))
        if text and name:
            self._last_id = max(self._last_id + 1, wall_ms)
            item = {"id": self._last_id, "name": name, "text": text, "own": message.get("player_id") == own_id}
            if voice := voices().get(text):
                item["voice"] = voice
            self._items.append(item)

    def latest(self) -> list[dict[str, Any]]:
        return list(self._items)


class RadioDesk:
    """The radio of one room. The relay calls it under its lock."""

    def __init__(self) -> None:
        self._sent: dict[str, float] = {}
        self._acted: dict[str, float] = {}
        self._requests: dict[str, tuple[str, float]] = {}

    def say(self, player_id: str, name: str, message: dict[str, Any], now: float) -> dict[str, Any] | None:
        """What everybody hears, or nothing."""
        text = clean_text(message.get("text"))
        if not text or now - self._sent.get(player_id, -SEND_GAP_S) < SEND_GAP_S:
            return None
        self._sent[player_id] = now
        preset = message.get("preset")
        request = REQUESTS.get(preset) if type(preset) is int else None
        if request:
            self._requests[request] = (name, now)
        return {"player_id": player_id, "name": name, "text": text}

    def may_act(self, player_id: str, now: float) -> bool:
        """Whether this player did not do anything by radio a moment ago."""
        if now - self._acted.get(player_id, -SEND_GAP_S) < SEND_GAP_S:
            return False
        self._acted[player_id] = now
        return True

    def left(self, player_id: str) -> None:
        self._sent.pop(player_id, None)
        self._acted.pop(player_id, None)

    def fulfilled(self, request: str) -> None:
        self._requests.pop(request, None)

    def requests(self, now: float) -> dict[str, str]:
        """Who asks for what: the last player for every request."""
        self._requests = {key: item for key, item in self._requests.items() if now - item[1] < REQUEST_S}
        return {key: item[0] for key, item in self._requests.items()}
