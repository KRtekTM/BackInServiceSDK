"""The chat over the radio of the cab and the hand-held one.

The game shows the prepared messages this module words and reports what its
player sent. The relay passes it on to everybody in the room, on foot too. What
a player asks for is confirmed by the dispatcher and then done. A prepared message goes
by its mark, which is also the name of its recording, and everybody reads it in their own
language; the Czech sentence goes along for older versions. The recordings are Czech. Where the room
does not allow that, its administrator is asked in the game first, and whoever
runs the relay sees the request in the launcher.
"""

from __future__ import annotations

from collections import deque
from functools import lru_cache
from pathlib import Path
from typing import Any

from .brno import in_brno
from .i18n import LANGUAGES, SOURCE, language, text as worded
from .model import TelemetrySnapshot
from .notices import MAX_SHOWN, STOPPED_KMH, clean_text, in_game, station_at, stations, wording
from .sounds import recording

LIGHTS, GRAFFITI = "tunnel_lights", "graffiti"
# Two messages of one player closer than this: the later one is thrown away.
# The game itself makes the player wait a little longer. It counts when they were said, because after
# a dropout those that have waited come together; so many of them pass at once and no more.
SEND_GAP_S = 2.0
SEND_BURST = 5
REQUEST_S = 600.0
SENT = 5
HANDSET_DIR = Path(__file__).with_name("static") / "handset"
VOICES_DIR = Path(__file__).with_name("static") / "radio"
# The dispatcher and the answer of the driver. They say the Czech texts "game.depot.missed" and "game.depot.reply".
DEPOT_VOICES = {"voice": "missed.wav", "reply": "reply.wav"}
DEPOT_DIR = Path(__file__).with_name("static") / "depot"


def handset_pictures(brno: bool = False) -> dict[str, str]:
    """What the game dresses the hand-held radio in; Brno has a channel of its own."""
    return {key: (HANDSET_DIR / name).resolve().as_posix() for key, name in (
        ("base", "handset.png"), ("normal", "handset_normal.png"), ("orm", "handset_orm.png"), ("screen", "screen_brno.png" if brno else "screen.png"))}


# The marks of the prepared messages. The recordings in static/radio say exactly the
# Czech texts under "radio." in the locales, so a changed text needs a new one.
_NAMES = ("lights_on", "lights_off", "graffiti", "fireworks", "ride", "ahead", "clear", "thanks")
# The hand-held radio does not reach from Brno to Prague and back. Who is there hears
# only the others there, no dispatcher, and has these messages instead.
_BRNO_NAMES = ("brno_here", "brno_dispatcher", "brno_metro", "brno_horse", "brno_clock", "brno_tram", "brno_thirst", "brno_thanks")
# What the players can ask the dispatcher for. She answers before the thing is done.
ORDERS = ("lights_on", "lights_off", "graffiti")
ASK_S = 60.0  # no answer is a refusal
# How long after a request she answers and after the answer it is done, on top of
# the time both take to say. Every game starts to play them a little later.
ANSWER_GAP_S, ACT_GAP_S = 0.7, 0.5
SPOKEN_S = 3.0  # when the recording is missing


@lru_cache(maxsize=1)
def marks() -> frozenset[str]:
    """Every mark that may come from the network."""
    return frozenset((*_NAMES, *_BRNO_NAMES, "answer_no", *(f"answer_{order}" for order in ORDERS),
                      *(f"station_{name}" for name in stations().values())))


def message_text(mark: str, lang: str) -> str:
    """A prepared message in this language."""
    if mark.startswith("station_"):
        name = next(name for name, own in stations().items() if own == mark.removeprefix("station_"))
        return wording("radio.waiting", lang, {"station": name})
    return worded(f"radio.{mark}", lang)


@lru_cache(maxsize=None)
def _marks_by_text(lang: str) -> dict[str, str]:
    return {message_text(mark, lang): mark for mark in marks()}


def mark_of(message: dict[str, Any], languages: tuple[str, ...] = (SOURCE,)) -> str | None:
    """The mark of a prepared message; an older version sends only its Czech text."""
    mark, text = message.get("mark"), clean_text(message.get("text"))
    if isinstance(mark, str) and mark in marks():
        return mark
    return next((found for lang in languages if (found := _marks_by_text(lang).get(text))), None)


MESSAGES = {name: message_text(name, SOURCE) for name in _NAMES}
ANSWERS = {order: message_text(f"answer_{order}", SOURCE) for order in ORDERS}
REFUSAL = message_text("answer_no", SOURCE)
DISPATCHER = worded("radio.dispatcher", SOURCE)
# What the player at the desk of the dispatcher's hall can say, to one driver or to everybody.
HALL_MARKS = frozenset(("wait", "signals", "station", "detail", "understood", "all_where", "all_stay", "all_delay", "all_resumed", "all_thanks"))
CONTROL = worded("radio.desk", SOURCE)  # a player at the desk of the dispatcher's hall


def hall_values(message: dict[str, Any]) -> dict[str, Any] | None:
    """The mark of a prepared message of the dispatcher and whom it is for; ``None`` for his own words."""
    mark, who, train = message.get("hall"), clean_text(message.get("who"), 64), message.get("train")
    if not isinstance(mark, str) or mark not in HALL_MARKS:
        return None
    if mark.startswith("all_"):
        return {"hall": mark}
    if type(train) is int and 0 <= train <= 999:
        return {"hall": mark, "train": train}
    return {"hall": mark, "who": who} if who else None


def hall_text(said: dict[str, Any], lang: str) -> str:
    who = worded("game.hall.train", lang, number=f"{said['train']:02d}") if "train" in said else said.get("who", "")
    return worded(f"game.hall.say.{said['hall']}", lang, who=who)


def offers(lit: bool, station: str | None, brno: bool = False) -> list[str]:
    """The marks of the prepared messages in the order of their numbers; "" cannot be sent now."""
    if brno:
        return list(_BRNO_NAMES)
    waiting = f"station_{stations()[station]}" if station in stations() else ""
    return ["lights_off" if lit else "lights_on", "graffiti", "fireworks", waiting, "ride", "ahead", "clear", "thanks"]


def presets(lit: bool, station: str | None, brno: bool = False, lang: str = SOURCE) -> list[str]:
    """The same messages as the player reads them."""
    return [message_text(mark, lang) if mark else "" for mark in offers(lit, station, brno)]


@lru_cache(maxsize=1)
def voices() -> dict[str, dict[str, object]]:
    """The recordings by the mark of what they say. The game knows a sound by its length."""
    found = ((mark, recording(VOICES_DIR / f"{mark}.wav")) for mark in sorted(marks()))
    return {mark: spec for mark, spec in found if spec}


def beep() -> dict[str, object] | None:
    """What the hand-held radio does when it fires the fireworks."""
    return recording(VOICES_DIR / "beep.wav")


def tones() -> dict[str, dict[str, object]]:
    """The beeps when somebody starts to speak and when they let the key go."""
    return {name: spec for name in ("start", "finish") if (spec := recording(VOICES_DIR / f"key_{name}.wav"))}


def depot_call() -> dict[str, object]:
    """What the dispatcher tells the one driver who missed the time to leave the depot, and the answer.

    They have no mark, so nobody can send them to the room. See ghost_depot.lua.
    """
    return {"tones": tones(), **{key: spec for key, name in DEPOT_VOICES.items() if (spec := recording(DEPOT_DIR / name))}}


def _request(order: str) -> str:
    return GRAFFITI if order == "graffiti" else LIGHTS


def _spoken_s(mark: str | None) -> float:
    return float(voices().get(mark, {}).get("seconds", SPOKEN_S))


# Which of them the administrator of the relay can fulfil, by number.
REQUESTS = {1: LIGHTS, 2: GRAFFITI}


# From the middle of a station: a platform is 100 m long, and on foot there is a hall behind it.
PLATFORM_CM, HALL_CM = 6000, 9000


def station_of(snapshot: TelemetrySnapshot) -> str | None:
    """The station the player walks in, or the one the driven train stands in."""
    avatar = snapshot.player_avatar
    on_foot = avatar is not None and avatar.mode == "onfoot"
    point = avatar.position if on_foot else snapshot.train.render_position
    if not on_foot and (point.x is None or point.y is None):
        point = snapshot.train.world_position
    if point.x is None or point.y is None:
        return None
    nearest = station_at(point.x, point.y)
    speed = snapshot.train.speed
    if not on_foot and (speed is None or abs(speed) >= STOPPED_KMH):
        return None
    return nearest[0] if nearest and nearest[1] <= (HALL_CM if on_foot else PLATFORM_CM) else None


def is_in_brno(snapshot: TelemetrySnapshot) -> bool:
    avatar = snapshot.player_avatar
    return avatar is not None and avatar.mode == "onfoot" and in_brno(avatar.position.x, avatar.position.y)


class RadioWatcher:
    """Finds what the player has said into the radio since the previous snapshot."""

    def __init__(self) -> None:
        self._last: int | None = None

    def update(self, snapshot: TelemetrySnapshot) -> list[dict[str, Any]]:
        if not snapshot.connected:
            return []
        said = [item for item in snapshot.radio if type(item.get("id")) is int]
        known = self._last
        if known is None and not said and not in_game(snapshot):
            return []  # the main menu tells nothing, also about what was said before
        self._last = max([item["id"] for item in said] + [known or 0])
        if known is None:
            return []  # said before this session began
        return [{"ask": item["ask"], "yes": item.get("yes")} if "ask" in item
                else self._said(item) for item in said if item["id"] > known]

    @staticmethod
    def _said(item: dict[str, Any]) -> dict[str, Any]:
        """The player reads a prepared message in the language of the game, the room gets it in Czech."""
        if item.get("desk") is True:
            # The dispatcher asks himself for nothing.
            prepared = hall_values(item)
            return {"text": hall_text(prepared, SOURCE) if prepared else item.get("text"), "desk": True, **(prepared or {})}
        said = {"text": item.get("text"), "preset": item.get("preset")}
        # Scripts of an older version know no marks, only the number of the message.
        mark = mark_of(item, LANGUAGES) if item.get("mark") or type(item.get("preset")) is int else None
        return {**said, "text": message_text(mark, SOURCE), "mark": mark} if mark else said


def ask_text(ask: object) -> dict[str, Any] | None:
    """The question for the game of the administrator."""
    if not isinstance(ask, dict) or type(ask.get("id")) is not int or ask.get("order") not in ORDERS:
        return None
    name = clean_text(ask.get("name"))
    return {"id": ask["id"], "text": clean_text(worded(f"radio.ask.{ask['order']}", language(), name=name), MAX_SHOWN)} if name else None


BRNO = "B"  # the channel; a message from Prague has none


class RadioLog:
    """The latest messages, numbered for the game, which shows each one once."""

    def __init__(self) -> None:
        self._items: dict[bool, deque[dict[str, Any]]] = {brno: deque(maxlen=SENT) for brno in (False, True)}
        self._last_id = 0

    def add(self, message: dict[str, Any], own_id: str | None, wall_ms: int) -> None:
        desk = message.get("desk") is True
        mark, name = None if desk else mark_of(message), clean_text(message.get("name"))
        prepared = hall_values(message) if desk else None
        text = message_text(mark, SOURCE) if mark else hall_text(prepared, SOURCE) if prepared else clean_text(message.get("text"))
        if text and name:
            self._last_id = max(self._last_id + 1, wall_ms)
            item = {"id": self._last_id, "name": name, "text": text, "own": message.get("player_id") == own_id,
                    "mark": mark, "desk": desk, "prepared": prepared, "dispatcher": message.get("player_id") == "" and mark is not None and mark.startswith("answer_")}
            # When it was said by the clock of the room; an older SDK does not tell.
            clock = message.get("game_time_sec")
            if type(clock) in (int, float) and 0 <= clock < 86400:
                item["time"] = f"{int(clock) // 3600}:{int(clock) // 60 % 60:02d}"
            if voice := voices().get(mark):
                item["voice"] = voice
            self._items[message.get("channel") == BRNO].append(item)

    def latest(self, brno: bool = False) -> list[dict[str, Any]]:
        """Those of the channel the player is on: Brno and Prague never mix, not even among the older ones."""
        lang = language()
        return [{**{key: value for key, value in item.items() if key not in ("mark", "dispatcher", "desk", "prepared")},
                 **({"text": message_text(item["mark"], lang)} if item["mark"] else {}),
                 **({"text": hall_text(item["prepared"], lang)} if item["prepared"] else {}),
                 **({"name": worded("radio.desk", lang), "dispatcher": True} if item["desk"] else {}),
                 **({"name": worded("radio.dispatcher", lang), "dispatcher": True} if item["dispatcher"] else {})} for item in self._items[brno]]


class RadioDesk:
    """The radio of one room. The relay calls it under its lock."""

    def __init__(self) -> None:
        # When a player was last heard, when that was said by their clock, and how many more may come at once.
        self._sent: dict[str, tuple[float, int | None, float]] = {}
        self._requests: dict[str, tuple[str, float]] = {}
        self._orders: deque[dict[str, Any]] = deque()
        self._asks: list[dict[str, Any]] = []
        self._last_ask = 0

    def say(self, player_id: str, name: str, message: dict[str, Any], now: float,
            chat: bool = True, actions: bool = False, brno: bool = False) -> dict[str, Any] | None:
        """What everybody hears, or nothing. Without the chat only the requests go through.

        ``actions`` says that this player needs no permission, ``brno`` that no dispatcher hears them.
        """
        mark = mark_of(message)
        # What the mark says counts, whatever sentence came with it.
        text = message_text(mark, SOURCE) if mark else clean_text(message.get("text"))
        order = mark if mark in ORDERS and not brno else None
        if not text or not (chat or order and actions) or not self._takes(player_id, message, now):
            return None
        if order and actions:
            self._answer(order, name, now + _spoken_s(mark))
        elif order:
            self._requests[_request(order)] = (name, now)
            if not any(order == item["order"] and item.get("yes", True) for item in [*self._asks, *self._orders]):
                self._last_ask += 1
                asked_at = now + _spoken_s(mark)
                self._asks.append({"id": self._last_ask, "order": order, "player_id": player_id, "name": name,
                                   "from": asked_at, "until": asked_at + ASK_S})
        elif not brno and type(preset := message.get("preset")) is int and preset in REQUESTS:
            # Another version of the SDK words it differently: only the launcher shows it.
            self._requests[REQUESTS[preset]] = (name, now)
        return {"player_id": player_id, "name": name, "text": text, **({"mark": mark} if mark else {})}

    def call(self, player_id: str, message: dict[str, Any], now: float) -> dict[str, Any] | None:
        """What the player at the desk of the dispatcher's hall says to everybody, or nothing.

        The room hears the control centre, not him, and whatever he says is no request.
        """
        prepared = hall_values(message)
        # What the mark says counts, whatever sentence came with it.
        text = hall_text(prepared, SOURCE) if prepared else clean_text(message.get("text"))
        if not text or not self._takes(player_id, message, now):
            return None
        return {"player_id": player_id, "name": CONTROL, "text": text, "desk": True, **(prepared or {})}

    def _takes(self, player_id: str, message: dict[str, Any], now: float) -> bool:
        """Whether it is not too soon after the last one."""
        said = message.get("said_ms")
        said = said if type(said) is int and 0 <= said < 2**53 else None
        if player_id in self._sent:
            at, before, more = self._sent[player_id]
            more = min(SEND_BURST, more + (now - at) / SEND_GAP_S) if SEND_GAP_S else SEND_BURST
            later = said is not None and before is not None and said > before  # a clock that went back tells nothing
            if more < 1 or (said - before if later else (now - at) * 1000) < SEND_GAP_S * 1000:
                return False
        else:
            more = SEND_BURST
        self._sent[player_id] = now, said, more - 1
        return True

    def _answer(self, order: str, name: str, after: float, yes: bool = True) -> None:
        # The same thing asked for twice is done once.
        if any(item["order"] == order and item["yes"] == yes for item in self._orders):
            return
        # She speaks to one player after another.
        start = max([after, *(item["act_at"] for item in self._orders)]) + ANSWER_GAP_S
        mark = f"answer_{order}" if yes else "answer_no"
        self._orders.append({"order": order, "name": name, "yes": yes, "mark": mark, "answer_at": start,
                             "answered": False, "act_at": start + _spoken_s(mark) + ACT_GAP_S})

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
                answers.append({"player_id": "", "name": DISPATCHER, "text": message_text(item["mark"], SOURCE), "mark": item["mark"]})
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
