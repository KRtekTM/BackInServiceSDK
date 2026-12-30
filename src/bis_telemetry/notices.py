"""Short messages about what happens in a multiplayer room.

A player's SDK reports what happened to that player (``NoticeWatcher``). The
relay decides what the room is told about, words it and sends it to the others
(``NoticeBoard``). A notice is only a text on the screen: it never starts
anything in another player's game.

Besides the Czech sentence, which older versions show, a notice carries its mark
and values, so that everybody reads it in their own language (``NoticeLog``).
"""

from __future__ import annotations

import math
import re
from collections import deque
from collections.abc import Collection, Iterable
from functools import lru_cache
from typing import Any

from .i18n import SOURCE, game_language, language, places, text as worded, texts
from .mapdata import load_map
from .model import TelemetrySnapshot

# What the relay can tell the room about, as the launcher offers it.
NOTICE_KINDS = ("joins", "admin", "crashes", "violations", "arrivals", "messages")
# The other messages of the game mostly matter only to the player who got them.
DEFAULT_NOTICES = frozenset(NOTICE_KINDS) - {"messages"}

MAX_TEXT = 120
MAX_SHOWN = 240  # some languages need more words
MAX_NAMES = 35
CRASH_WINDOW_S = 0.7
CRASH_QUIET_S = 5.0
SPEEDING_QUIET_S = 15.0
RATE_WINDOW_S = 10.0
RATE_LIMIT = 8

STATION_CM = 14000
LEFT_STATION_CM = 20000
JUMP_CM = 50000
STOPPED_KMH = 1.0

_CRASH = "vlak narazil"
_LOSS = "ztrácíte"
_POINTS = "zkušenostních bodů"
# Hints for the player who did something, and what every game says by itself.
_PRIVATE = re.compile(
    r"nelze|nemáte|chybí vám|nevlastníte|není aktivní|nápověd|blokov|nepodařilo|tutorial"
    r"|provoz metra|napájecí kabel|tabulka destinace|jízdní řád vytvořen",
    re.IGNORECASE,
)


def _plain(value: str) -> str:
    # One of the German texts begins with a soft hyphen nobody sees.
    return value.replace("\u00ad", "").strip(" .!").casefold()


# The same messages in the languages of the game, from its own translations. Some
# of its texts are only Czech, so the Czech words count in every language.
_CRASHES = tuple(map(_plain, (_CRASH, "The train has crashed", "Der Zug hatte einen Unfall", "Поезд разбился", "Поїзд зіткнувся")))
_HINTS = frozenset(map(_plain, (
    "Není aktivní žádný úkol pro nápovědu", "There are no active tasks for help", "Für diesen Hinweis ist keine Aufgabe aktiv",
    "Ни одно задание помощи не активно", "Немає активного завдання для підказки",
    "Nápověda aktivována", "Help activated", "Hinweise aktiviert", "Помощь активирована", "Допомога активована",
)))
# What the others are told in their own language; the first wording is the one sent to older versions.
_PHRASES = {
    "ars": ("Zásah ARS", "ARS intervention", "ARS-Einsatz", "Вмешательство ARS", "Втручання ARS"),
    "slow_down": ("Zpomal!", "Slow down!", "Langsam fahren!", "Сбавьте скорость!", "Зменшіть швидкість!"),
}
_MARKS = {_plain(wording): mark for mark, wordings in _PHRASES.items() for wording in wordings}


def parse_notices(value: str) -> frozenset[str]:
    """The kinds in a comma separated list; ``all`` and ``none`` work too."""
    names = {item.strip().lower() for item in value.split(",") if item.strip()}
    if names == {"all"}:
        return frozenset(NOTICE_KINDS)
    if names <= {"none"}:
        return frozenset()
    unknown = names - set(NOTICE_KINDS)
    if unknown:
        raise ValueError(worded("runtime.notice_kind", unknown=", ".join(sorted(unknown)), options=", ".join(("all", "none", *NOTICE_KINDS))))
    return frozenset(names)


def in_game(snapshot: TelemetrySnapshot) -> bool:
    """Whether the game tells what has happened in it: not in the main menu nor while a map is loading."""
    return snapshot.world_id not in (None, "", "StartMenu")


def clean_text(value: Any, limit: int = MAX_TEXT) -> str:
    """One printable line of limited length."""
    text = value if isinstance(value, str) else ""
    text = " ".join("".join(char if char.isprintable() else " " for char in text).split())
    return text if len(text) <= limit else text[: limit - 1].rstrip() + "…"


def _private(lines: list[str]) -> bool:
    return bool(_PRIVATE.search(" ".join(lines))) or any(_plain(line) in _HINTS for line in lines)


def game_message(text: Any, spoken: str | None = SOURCE) -> dict[str, Any] | None:
    """What a message on the game's screen means for the others, if anything.

    ``spoken`` is the language of the game. Only the Czech words are known well
    enough to tell what is private: in another language, or in one that is not
    known, a message the SDK does not recognise stays with its player.
    """
    lines = [line.strip() for line in str(text or "").splitlines() if line.strip()]
    if not lines:
        return None
    if _plain(lines[0]).startswith(_CRASHES):
        return {"kind": "crashes"}
    if _private(lines):
        return None
    foreign = spoken != SOURCE
    points = [line for line in lines if _POINTS in line]
    loss = any(line.lower().startswith(_LOSS) for line in points)
    said = [line for line in lines if line not in points]
    mark = _MARKS.get(_plain(said[0])) if said else None
    # In another language the points under it are not known, they are nobody else's business.
    if mark and (foreign or len(said) == 1):
        return {"kind": "violations" if loss or foreign and mark == "ars" else "messages", "text": _PHRASES[mark][0], "mark": mark}
    told = clean_text(" ".join(said))
    if not told or foreign and not loss:
        return None
    return {"kind": "violations" if loss else "messages", "text": told}


@lru_cache(maxsize=1)
def stations() -> dict[str, str]:
    """The names used in the texts for the stations the game calls by their Czech names."""
    return {name: key.removeprefix("station.") for key, name in texts(SOURCE).items() if key.startswith("station.")}


def station_name(name: str, lang: str) -> str:
    return worded(f"station.{stations()[name]}", lang) if name in stations() else name


def wording(key: str, lang: str, values: dict[str, Any]) -> str:
    """A text with its values; a station gets its name in that language."""
    if "station" in values:
        values = {**values, "station": station_name(values["station"], lang)}
    return worded(key, lang, **values)


def received_mark(message: dict[str, Any]) -> tuple[str, dict[str, Any]] | None:
    """The mark and values of a notice from the network; ``None`` when they cannot be used."""
    mark, given = message.get("mark"), message.get("values")
    if not isinstance(mark, str) or f"notice.{mark}" not in texts(SOURCE):
        return None
    given, values = given if isinstance(given, dict) else {}, {}
    for name in places(f"notice.{mark}"):
        value = given.get(name)
        if name == "speed":
            if type(value) is not int or not 0 < value < 1000:
                return None
        elif name == "names":
            if not isinstance(value, list) or not 2 <= len(value) <= MAX_NAMES or not all(isinstance(item, str) for item in value):
                return None
            value = [clean_text(item) for item in value]
            if not all(value):
                return None
        else:
            value = clean_text(value)
            if not value:
                return None
        values[name] = value
    return mark, values


def station_at(x: float, y: float) -> tuple[str, float] | None:
    """The nearest station and its distance."""
    nearest = None
    for station in load_map().get("game_stations") or []:
        # 80 is the far end of Dejvická, next to its sidings.
        if str(station.get("id")) == "80" or station.get("world_x") is None or station.get("world_y") is None:
            continue
        distance = math.hypot(x - station["world_x"], y - station["world_y"])
        if nearest is None or distance < nearest[1]:
            nearest = (str(station.get("name")), distance)
    return nearest


class NoticeWatcher:
    """Finds what happened to the local player since the previous snapshot."""

    def __init__(self) -> None:
        self._message_id: int | None = None
        self._crash: Any = None
        self._crash_known = False
        self._speeding = True
        self._speeding_quiet_until = 0.0
        self._place: tuple[float, float] | None = None
        self._world_id: str | None = None
        self._station: str | None = None

    def update(self, snapshot: TelemetrySnapshot, now: float) -> list[dict[str, Any]]:
        if not snapshot.connected:
            return []
        return [*self._messages(snapshot), *self._crashes(snapshot),
                *self._driving(snapshot, now), *self._arrivals(snapshot)]

    def _messages(self, snapshot: TelemetrySnapshot) -> Iterable[dict[str, Any]]:
        messages = [item for item in snapshot.messages if isinstance(item, dict) and type(item.get("id")) is int]
        known = self._message_id
        if known is None and not messages and not in_game(snapshot):
            return  # the main menu tells nothing, also about what was written before
        self._message_id = max([item["id"] for item in messages] + [known or 0])
        if known is None:
            return  # written before this session began
        spoken = snapshot.language or game_language()
        for item in messages:
            if item["id"] > known and (notice := game_message(item.get("text"), spoken)):
                yield notice

    def _crashes(self, snapshot: TelemetrySnapshot) -> Iterable[dict[str, Any]]:
        crash = snapshot.crash or {}
        count, known = crash.get("count"), self._crash_known
        changed = count is not None and count != self._crash
        self._crash_known = known or count is not None or in_game(snapshot)
        if count is not None:
            self._crash = count
        if changed and known and isinstance(crash.get("with"), str):
            yield {"kind": "crashes", "with": crash["with"]}

    def _driving(self, snapshot: TelemetrySnapshot, now: float) -> Iterable[dict[str, Any]]:
        speeding = snapshot.multiplayer_train_owned is True and snapshot.train.ars_warning is True
        started = speeding and not self._speeding
        self._speeding = speeding
        if started and now >= self._speeding_quiet_until:
            self._speeding_quiet_until = now + SPEEDING_QUIET_S
            speed = snapshot.train.speed
            yield {"kind": "violations", "speed": round(abs(speed)) if speed is not None else None}

    def _arrivals(self, snapshot: TelemetrySnapshot) -> Iterable[dict[str, Any]]:
        # The other position is computed along the track and can be mirrored.
        point, speed = snapshot.train.render_position, snapshot.train.speed
        if point.x is None or point.y is None:
            point = snapshot.train.world_position
        if snapshot.multiplayer_train_owned is not True or point.x is None or point.y is None:
            self._place = None
            return
        before, self._place = self._place, (point.x, point.y)
        jumped = (before is None or snapshot.world_id != self._world_id
                  or math.hypot(point.x - before[0], point.y - before[1]) > JUMP_CM)
        self._world_id = snapshot.world_id
        nearest = station_at(point.x, point.y)
        if nearest is None or nearest[1] > LEFT_STATION_CM:
            self._station = None
        elif jumped:
            # The game began here, nobody arrived.
            self._station = nearest[0] if nearest[1] <= STATION_CM else None
        elif (nearest[1] <= STATION_CM and nearest[0] != self._station
              and speed is not None and abs(speed) < STOPPED_KMH):
            self._station = nearest[0]
            yield {"kind": "arrivals", "text": nearest[0]}


class NoticeBoard:
    """Words the notices of one room. The relay calls it under its lock."""

    def __init__(self, enabled: Collection[str] = DEFAULT_NOTICES) -> None:
        self.enabled = frozenset(enabled) & set(NOTICE_KINDS)
        self._rates: dict[str, deque[float]] = {}
        self._crashes: list[set[str]] = []
        self._crash_due = 0.0
        self._recent: list[tuple[float, frozenset[str]]] = []

    def joined(self, name: str) -> dict[str, Any] | None:
        return self._notice("joins", "joined", name=name)

    def left(self, player_id: str, name: str) -> dict[str, Any] | None:
        self._rates.pop(player_id, None)
        return self._notice("joins", "left", name=name)

    def sent_away(self, name: str, blocked: bool) -> dict[str, Any]:
        """Always told: the others would wonder where the player went."""
        return self._told("settings", "blocked" if blocked else "kicked", name=name)

    def new_admin(self, name: str) -> dict[str, Any] | None:
        return self._notice("admin", "admin", name=name)

    def option_changed(self, name: str, enabled: bool) -> dict[str, Any] | None:
        """Always told: it changes what every player sees or may do."""
        mark = f"option.{name}.{'on' if enabled else 'off'}"
        return self._told("settings", mark) if f"notice.{mark}" in texts(SOURCE) else None

    def lights_switched(self, name: str, enabled: bool) -> dict[str, Any]:
        """A player did it by radio. Like the other options it is always told."""
        return self._told("settings", "lights_on_by" if enabled else "lights_off_by", name=name)

    def washed(self, name: str) -> dict[str, Any]:
        return self._told("settings", "washed", name=name)

    def reported(self, player_id: str, name: str, message: dict[str, Any], now: float) -> dict[str, Any] | None:
        """A notice for the other players from one player's report."""
        kind = message.get("kind")
        if kind not in ("crashes", "violations", "arrivals", "messages") or kind not in self.enabled:
            return None
        sent = self._rates.setdefault(player_id, deque())
        while sent and now - sent[0] > RATE_WINDOW_S:
            sent.popleft()
        if len(sent) >= RATE_LIMIT:
            return None
        sent.append(now)
        text = clean_text(message.get("text"))
        if kind == "crashes":
            self._crashed(player_id, message.get("with"), now)
            return None
        if kind == "violations" and not text:
            speed = message.get("speed")
            if type(speed) is int and 0 < speed < 1000:
                return self._notice(kind, "speeding_at", name=name, speed=speed)
            return self._notice(kind, "speeding", name=name)
        # An older version tells only the text, and in a game of another language also its hints.
        if not text or _private([text]):
            return None
        if kind == "arrivals":
            return self._notice(kind, "arrived", name=name, station=text)
        if mark := _MARKS.get(_plain(text)):
            return self._notice(kind, mark, name=name)
        return self._notice(kind, "said", name=name, text=text)

    def _crashed(self, player_id: str, other: Any, now: float) -> None:
        # Every participant reports the crash, some of them twice: what the
        # game wrote, and with whom. Wait for all of it.
        if not self._crashes:
            self._crash_due = now + CRASH_WINDOW_S
        together = {player_id} | ({other} if isinstance(other, str) and other else set())
        apart = []
        for group in self._crashes:
            if group & together:
                together |= group
            else:
                apart.append(group)
        self._crashes = [*apart, together]

    def due(self, now: float, names: dict[str, str]) -> list[dict[str, Any]]:
        """The crashes everybody involved had time to report."""
        if not self._crashes or now < self._crash_due:
            return []
        groups, self._crashes = self._crashes, []
        self._recent = [item for item in self._recent if now - item[0] < CRASH_QUIET_S]
        notices = []
        for group in groups:
            players = frozenset(group & names.keys())
            if not players or any(players <= known for _, known in self._recent):
                continue
            self._recent.append((now, players))
            listed = sorted(names[player] for player in players)
            if notice := (self._notice("crashes", "crash", name=listed[0]) if len(listed) == 1
                          else self._notice("crashes", "crash_together", names=listed)):
                notices.append(notice)
        return notices

    def _notice(self, kind: str, mark: str, **values: Any) -> dict[str, Any] | None:
        return self._told(kind, mark, **values) if kind in self.enabled else None

    @staticmethod
    def _told(kind: str, mark: str, **values: Any) -> dict[str, Any]:
        return {"kind": kind, "text": clean_text(wording(f"notice.{mark}", SOURCE, values)), "mark": mark, "values": values}


class NoticeLog:
    """The latest notices, numbered for the game, which shows each one once."""

    KEEP_S = 45.0
    KEEP = 6

    def __init__(self) -> None:
        self._items: deque[tuple[float, dict[str, Any]]] = deque(maxlen=self.KEEP)
        self._last_id = 0

    def add(self, notice: dict[str, Any], now: float, wall_ms: int) -> None:
        text, marked = clean_text(notice.get("text")), received_mark(notice)
        if text or marked:
            self._last_id = max(self._last_id + 1, wall_ms)
            self._items.append((now, {"id": self._last_id, "text": text, "marked": marked}))

    def latest(self, now: float) -> list[dict[str, Any]]:
        """In the language of this player; the sentence that came along when the mark is not known."""
        lang = language()
        return [{"id": item["id"], "text": clean_text(wording(f"notice.{item['marked'][0]}", lang, item["marked"][1]), MAX_SHOWN)
                 if item["marked"] else item["text"]} for at, item in self._items if now - at < self.KEEP_S]
