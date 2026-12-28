"""The chat over the radio of the cab and the hand-held one.

The game shows the prepared messages this module words and reports what its
player sent. The relay passes it on to everybody in the room, on foot too. What
a player asks for is confirmed by the dispatcher and then done. Where the room
does not allow that, its administrator is asked in the game first, and whoever
runs the relay sees the request in the launcher.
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
# What the dispatcher answers before the thing is done.
DISPATCHER = "Dispečerka"
ANSWERS = {
    "lights_on": "Dispečink, rozumím, provedu. Rozsvěcuji světla v tunelech.",
    "lights_off": "Dispečink, rozumím, provedu. Zhasínám světla v tunelech.",
    "graffiti": "Dispečink, rozumím, provedu. Posílám do tunelů úklidovou četu.",
}
REFUSAL = "Dispečink, rozumím, ale teď to bohužel nejde. Žádost zamítám."
# What the administrator of the room is asked, in the words after "Hráč Eva prosí o".
ASKS = {
    "lights_on": "rozsvícení světel v tunelech",
    "lights_off": "zhasnutí světel v tunelech",
    "graffiti": "umytí graffiti",
}
ASK_S = 60.0  # no answer is a refusal
# How long after a request she answers and after the answer it is done, on top of
# the time both take to say. Every game starts to play them a little later.
ANSWER_GAP_S, ACT_GAP_S = 0.7, 0.5
SPOKEN_S = 3.0  # when the recording is missing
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
    files.update({text: f"answer_{name}" for name, text in ANSWERS.items()} | {REFUSAL: "answer_no"})
    files.update({_waiting_at(station): f"station_{name}" for station, name in STATIONS.items()})
    found = ((text, recording(VOICES_DIR / f"{name}.wav")) for text, name in files.items())
    return {text: spec for text, spec in found if spec}


def beep() -> dict[str, object] | None:
    """What the hand-held radio does when it fires the fireworks."""
    return recording(VOICES_DIR / "beep.wav")


def _request(order: str) -> str:
    return GRAFFITI if order == "graffiti" else LIGHTS


def _spoken_s(text: str) -> float:
    return float(voices().get(text, {}).get("seconds", SPOKEN_S))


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
        return [{"ask": item["ask"], "yes": item.get("yes")} if "ask" in item
                else {"text": item.get("text"), "preset": item.get("preset")} for item in said if item["id"] > known]


def ask_text(ask: object) -> dict[str, Any] | None:
    """The question for the game of the administrator."""
    if not isinstance(ask, dict) or type(ask.get("id")) is not int or ask.get("order") not in ASKS:
        return None
    name = clean_text(ask.get("name"))
    return {"id": ask["id"], "text": f"Hráč {name} prosí vysílačkou o {ASKS[ask['order']]}."} if name else None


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
        self._requests: dict[str, tuple[str, float]] = {}
        self._orders: deque[dict[str, Any]] = deque()
        self._asks: list[dict[str, Any]] = []
        self._last_ask = 0

    def say(self, player_id: str, name: str, message: dict[str, Any], now: float,
            chat: bool = True, actions: bool = False) -> dict[str, Any] | None:
        """What everybody hears, or nothing. Without the chat only the requests go through.

        ``actions`` says that this player needs no permission.
        """
        text = clean_text(message.get("text"))
        order = next((key for key in ANSWERS if MESSAGES[key] == text), None)
        if not text or not (chat or order and actions) or now - self._sent.get(player_id, -SEND_GAP_S) < SEND_GAP_S:
            return None
        self._sent[player_id] = now
        if order and actions:
            self._answer(order, name, now + _spoken_s(text))
        elif order:
            self._requests[_request(order)] = (name, now)
            if not any(order == item["order"] and item.get("yes", True) for item in [*self._asks, *self._orders]):
                self._last_ask += 1
                asked_at = now + _spoken_s(text)
                self._asks.append({"id": self._last_ask, "order": order, "player_id": player_id, "name": name,
                                   "from": asked_at, "until": asked_at + ASK_S})
        elif type(preset := message.get("preset")) is int and preset in REQUESTS:
            # Another version of the SDK words it differently: only the launcher shows it.
            self._requests[REQUESTS[preset]] = (name, now)
        return {"player_id": player_id, "name": name, "text": text}

    def _answer(self, order: str, name: str, after: float, yes: bool = True) -> None:
        # The same thing asked for twice is done once.
        if any(item["order"] == order and item["yes"] == yes for item in self._orders):
            return
        # She speaks to one player after another.
        start = max([after, *(item["act_at"] for item in self._orders)]) + ANSWER_GAP_S
        text = ANSWERS[order] if yes else REFUSAL
        self._orders.append({"order": order, "name": name, "yes": yes, "text": text, "answer_at": start,
                             "answered": False, "act_at": start + _spoken_s(text) + ACT_GAP_S})

    def ask(self, now: float) -> dict[str, Any] | None:
        """What the administrator of the room is asked now."""
        for item in [item for item in self._asks if now >= item["until"]]:
            self._asks.remove(item)
            # The launcher still shows it, there it can be done later.
            self._answer(item["order"], item["name"], now, False)
        return next(({"id": item["id"], "name": item["name"], "order": item["order"]}
                     for item in self._asks if now >= item["from"]), None)

    def decide(self, ask_id: object, yes: object, now: float) -> None:
        """The administrator of the room answers."""
        item = next((item for item in self._asks if type(ask_id) is int and item["id"] == ask_id), None)
        if item and type(yes) is bool:
            self._asks.remove(item)
            self._requests.pop(_request(item["order"]), None)
            self._answer(item["order"], item["name"], now, yes)

    def due(self, now: float) -> tuple[list[dict[str, Any]], list[tuple[str, str]]]:
        """What the dispatcher says now, and what is to be done now and for whom."""
        answers, done = [], []
        for item in self._orders:
            if not item["answered"] and now >= item["answer_at"]:
                item["answered"] = True
                answers.append({"player_id": "", "name": DISPATCHER, "text": item["text"]})
        while self._orders and now >= self._orders[0]["act_at"]:
            item = self._orders.popleft()
            if item["yes"]:
                done.append((item["order"], item["name"]))
        return answers, done

    def left(self, player_id: str) -> None:
        self._sent.pop(player_id, None)
        self._asks = [item for item in self._asks if item["player_id"] != player_id]

    def fulfilled(self, request: str) -> None:
        self._requests.pop(request, None)
        self._asks = [item for item in self._asks if _request(item["order"]) != request]

    def requests(self, now: float) -> dict[str, str]:
        """Who asks for what: the last player for every request."""
        self._requests = {key: item for key, item in self._requests.items() if now - item[1] < REQUEST_S}
        return {key: item[0] for key, item in self._requests.items()}
