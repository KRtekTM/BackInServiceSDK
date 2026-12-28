"""Short messages about what happens in a multiplayer room.

A player's SDK reports what happened to that player (``NoticeWatcher``). The
relay decides what the room is told about, words it and sends it to the others
(``NoticeBoard``). A notice is only a text on the screen: it never starts
anything in another player's game.
"""

from __future__ import annotations

import math
import re
from collections import deque
from collections.abc import Collection, Iterable
from typing import Any

from .mapdata import load_map
from .model import TelemetrySnapshot

# What the relay can tell the room about, as the launcher offers it.
NOTICE_LABELS = {
    "joins": "Připojení a odpojení hráčů",
    "admin": "Nový správce místnosti",
    "crashes": "Srážky a nárazy",
    "violations": "Zásahy ARS, rychlost a jiné postihy",
    "arrivals": "Příjezdy do stanic",
    "messages": "Ostatní hlášky hry",
}
NOTICE_KINDS = tuple(NOTICE_LABELS)
# The other messages of the game mostly matter only to the player who got them.
DEFAULT_NOTICES = frozenset(NOTICE_KINDS) - {"messages"}

# What the room hears when its administrator changes an option. These are always
# told: they change what every player sees or may do.
OPTION_TEXTS = {
    ("tunnel_lights", True): "Tunely se rozsvítily.",
    ("tunnel_lights", False): "Tunely zhasly.",
    ("radio_chat", True): "Chat přes vysílačku je zapnutý.",
    ("radio_chat", False): "Chat přes vysílačku je vypnutý.",
    ("shared_passengers", True): "Cestující ve stanicích jsou teď společní.",
    ("shared_passengers", False): "Cestující ve stanicích má teď každý svoje.",
    ("radio_actions", True): "Dispečerka teď na požádání vysílačkou plní prosby a ruční vysílačka odpálí ohňostroj.",
    ("radio_actions", False): "O prosbách vysílačkou teď rozhoduje správce místnosti.",
    ("buy_equipment", True): "Fix, sprej a vysílačku si teď každý musí koupit v obchodě.",
    ("buy_equipment", False): "Fix, sprej a vysílačku má teď každý hráč rovnou.",
    ("ars_limits", True): "Limity ARS jsou zapnuté, zase hlídají rychlost.",
    ("ars_limits", False): "Limity ARS jsou vypnuté, rychlost nehlídají.",
}

MAX_TEXT = 120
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
# Hints for the player who did something, and what every game says by itself.
_PRIVATE = re.compile(
    r"nelze|nemáte|chybí vám|nevlastníte|není aktivní|nápověd|blokov|nepodařilo|tutorial"
    r"|provoz metra|napájecí kabel|tabulka destinace|jízdní řád vytvořen",
    re.IGNORECASE,
)


def parse_notices(value: str) -> frozenset[str]:
    """The kinds in a comma separated list; ``all`` and ``none`` work too."""
    names = {item.strip().lower() for item in value.split(",") if item.strip()}
    if names == {"all"}:
        return frozenset(NOTICE_KINDS)
    if names <= {"none"}:
        return frozenset()
    unknown = names - set(NOTICE_KINDS)
    if unknown:
        raise ValueError(f"neznámý druh zprávy: {', '.join(sorted(unknown))}; možnosti: all, none, {', '.join(NOTICE_KINDS)}")
    return frozenset(names)


def clean_text(value: Any) -> str:
    """One printable line of limited length."""
    text = value if isinstance(value, str) else ""
    text = " ".join("".join(char if char.isprintable() else " " for char in text).split())
    return text if len(text) <= MAX_TEXT else text[: MAX_TEXT - 1].rstrip() + "…"


def game_message(text: Any) -> dict[str, Any] | None:
    """What a message on the game's screen means for the others, if anything."""
    lines = [line.strip() for line in str(text or "").splitlines() if line.strip()]
    if not lines:
        return None
    if lines[0].lower().startswith(_CRASH):
        return {"kind": "crashes"}
    if _PRIVATE.search(" ".join(lines)):
        return None
    points = [line for line in lines if "zkušenostních bodů" in line]
    said = clean_text(" ".join(line for line in lines if line not in points))
    if not said:
        return None
    loss = any(line.lower().startswith(_LOSS) for line in points)
    return {"kind": "violations" if loss else "messages", "text": said}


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
        self._message_id = max([item["id"] for item in messages] + [known or 0])
        if known is None:
            return  # written before this session began
        for item in messages:
            if item["id"] > known and (notice := game_message(item.get("text"))):
                yield notice

    def _crashes(self, snapshot: TelemetrySnapshot) -> Iterable[dict[str, Any]]:
        crash = snapshot.crash or {}
        count, known = crash.get("count"), self._crash_known
        changed = count is not None and count != self._crash
        self._crash_known = True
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
        return self._notice("joins", f"Hráč {name} se připojil.")

    def left(self, player_id: str, name: str) -> dict[str, Any] | None:
        self._rates.pop(player_id, None)
        return self._notice("joins", f"Hráč {name} se odpojil.")

    def new_admin(self, name: str) -> dict[str, Any] | None:
        return self._notice("admin", f"Novým správcem místnosti je hráč {name}.")

    def option_changed(self, name: str, enabled: bool) -> dict[str, Any] | None:
        text = OPTION_TEXTS.get((name, enabled))
        return {"kind": "settings", "text": text} if text else None

    def lights_switched(self, name: str, enabled: bool) -> dict[str, Any]:
        """A player did it by radio. Like the other options it is always told."""
        return {"kind": "settings", "text": clean_text(f"Hráč {name} vysílačkou {'rozsvítil' if enabled else 'zhasnul'} tunely.")}

    def washed(self, name: str) -> dict[str, Any]:
        return {"kind": "settings", "text": clean_text(f"Graffiti je umyté, vysílačkou o to požádal hráč {name}.")}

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
            at = f" ({speed} km/h)" if type(speed) is int and 0 < speed < 1000 else ""
            return self._notice(kind, f"Hráč {name} překročil povolenou rychlost{at}.")
        if not text:
            return None
        return self._notice(kind, f"Hráč {name} přijel do stanice {text}." if kind == "arrivals" else f"Hráč {name}: {text}")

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
            text = (f"Hráč {listed[0]} narazil vlakem." if len(listed) == 1
                    else f"Srazily se soupravy hráčů {', '.join(listed[:-1])} a {listed[-1]}.")
            if notice := self._notice("crashes", text):
                notices.append(notice)
        return notices

    def _notice(self, kind: str, text: str) -> dict[str, Any] | None:
        return {"kind": kind, "text": clean_text(text)} if kind in self.enabled else None


class NoticeLog:
    """The latest notices, numbered for the game, which shows each one once."""

    KEEP_S = 45.0
    KEEP = 6

    def __init__(self) -> None:
        self._items: deque[tuple[float, dict[str, Any]]] = deque(maxlen=self.KEEP)
        self._last_id = 0

    def add(self, notice: dict[str, Any], now: float, wall_ms: int) -> None:
        text = clean_text(notice.get("text"))
        if text:
            self._last_id = max(self._last_id + 1, wall_ms)
            self._items.append((now, {"id": self._last_id, "text": text}))

    def latest(self, now: float) -> list[dict[str, Any]]:
        return [item for at, item in self._items if now - at < self.KEEP_S]
