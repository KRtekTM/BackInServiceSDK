"""The rooms in the menu of the game: what the menu shows and what the player chose there.

The BisGhost mod draws the screen. It says through the telemetry stream whether
the screen is open and what was clicked (``hear``), and gets back what to draw
through the ghost feed (``payload``). Steam is signed in only while the screen
is open or while the player is in a room.
"""

from __future__ import annotations

import json
import os
import re
import secrets
import threading
import time
from collections.abc import Callable, Collection
from pathlib import Path
from typing import Any

from .i18n import text
from .keepsafe import protect, reveal
from .model import _as_int, _as_str
from .notices import DEFAULT_NOTICES, NOTICE_KINDS
from .paths import sdk_home
from .peer_room import PeerClient, PeerRoom, RoomPlan
from .room_list import RULES, find_room, permanent_room, permanent_rooms, room_rows
from .roomrules import MAX_PASSWORD, MAX_PLAYERS, BlockList, clean_limit, clean_room_name

LIST_S = 30.0  # how often the list is asked for while somebody looks at it
FRESH_S = 5.0  # how long to wait for a fresh list before joining with an old one
PATIENCE_S = 10.0
OLD_COMMAND_S = 15.0
MAX_ROWS = 60
_ROOM_ID = re.compile(r"[0-9a-f]{32}")


def steam_blocks() -> BlockList:
    return BlockList(sdk_home() / "mp_blocked_steam.json")


class OwnRoom:
    """The one room this player has founded, remembered for the next time."""

    def __init__(self, path: Path | None = None) -> None:
        self._path = path or sdk_home() / "mp_own_room.json"
        try:
            data = json.loads(self._path.read_text(encoding="utf-8"))
        except (OSError, UnicodeError, ValueError):
            data = {}
        data = data if isinstance(data, dict) else {}
        room_id = data.get("room_id")
        self.room_id = room_id if isinstance(room_id, str) and _ROOM_ID.fullmatch(room_id) else ""
        self.name = clean_room_name(data.get("name"))
        self.max_players = clean_limit(data.get("max_players")) or MAX_PLAYERS
        rules, notices = data.get("rules"), data.get("notices")
        # Up to SDK 0.3.104 a room had the rules of a permanent one.
        self.rules = dict((permanent_room(rules) or permanent_rooms()[0]).rules)
        if isinstance(rules, dict):
            self.rules.update({rule: rules[rule] for rule in RULES if type(rules.get(rule)) is bool})
        self.notices = _known(notices, NOTICE_KINDS) if isinstance(notices, list) else _known(DEFAULT_NOTICES, NOTICE_KINDS)
        self.password = reveal(_as_str(data.get("password_sealed")) or "")

    def change(self, name: str, password: str, max_players: int, rules: dict[str, bool], notices: list[str]) -> None:
        self.room_id = self.room_id or secrets.token_hex(16)
        self.name, self.password, self.max_players, self.rules, self.notices = name, password, max_players, rules, notices
        document = {"room_id": self.room_id, "name": name, "max_players": max_players, "rules": rules, "notices": notices,
                    "password_sealed": protect(password)}
        try:
            self._path.parent.mkdir(parents=True, exist_ok=True)
            temporary = self._path.with_suffix(f".{os.getpid()}.tmp")
            temporary.write_text(json.dumps(document, ensure_ascii=False), encoding="utf-8")
            temporary.replace(self._path)
        except OSError:
            pass  # only the next opening will not know it

    def plan(self) -> RoomPlan:
        return RoomPlan(self.name, dict(self.rules), self.password, self.max_players, room_id=self.room_id,
                        notices=tuple(self.notices))

    def shown(self) -> dict[str, Any]:
        """For the form. The password itself stays here, the game only learns that there is one."""
        return {"name": self.name, "max_players": self.max_players, "rules": self.rules, "notices": self.notices,
                "password": bool(self.password)}


class GameRooms:
    """``tick`` is called over and over by one thread; the rest from any thread."""

    def __init__(self, link: Callable[[], Any], game_runs: Callable[[], bool], player_name: Callable[[], str],
                 *, own: OwnRoom | None = None, blocks: BlockList | None = None,
                 clock: Callable[[], float] = time.monotonic) -> None:
        self._link, self._game_runs, self._player_name = link, game_runs, player_name
        self._clock = clock
        self.own = own or OwnRoom()
        self._blocks = blocks
        self._lock = threading.RLock()
        self._room: PeerRoom | None = None
        self._thread: threading.Thread | None = None
        self._stop = threading.Event()
        self._open = False
        self._ack = 0
        # What the player chose, until the list is fresh: room key, password, the ads before.
        self._job: tuple[str, str, Any, float] | None = None
        self._chosen = ""
        self._asked_at = -float("inf")
        self._text, self._reason = "", ""
        self._was_inside = False
        self._ended: dict[str, Any] | None = None

    # From the game

    def hear(self, menu: Any) -> None:
        """What the menu of the game says now."""
        menu = menu if isinstance(menu, dict) else {}
        with self._lock:
            opened, self._open = menu.get("open") is True and not self._open, menu.get("open") is True
            if opened and not self._was_inside:
                self._text = self._reason = ""
            number = _as_int(menu.get("id")) or 0
            # What was clicked before this launcher was here does not count any more.
            if number <= self._ack or number / 1000 < time.time() - OLD_COMMAND_S:
                return
            self._ack = number
            action = menu.get("do")
            if action == "refresh":
                self._text = self._reason = ""
                self._asked_at = -float("inf")
            elif action == "join":
                self._choose(_as_str(menu.get("key")) or "", _password(menu.get("password")))
            elif action == "create":
                self._create(menu)
            elif action == "leave":
                self._leave()

    def _create(self, menu: dict[str, Any]) -> None:
        name, limit = clean_room_name(menu.get("name")), clean_limit(menu.get("limit"))
        rules, notices = menu.get("rules"), menu.get("notices")
        if not name or limit is None or not isinstance(rules, str) or not isinstance(notices, str):
            self._text, self._reason = text("rooms.bad_limit", limit=MAX_PLAYERS) if name else text("rooms.no_name"), "form"
            return
        password = self.own.password if menu.get("keep_password") is True else _password(menu.get("password"))
        chosen = _known(rules.split(), RULES)
        self.own.change(name, password, limit, {rule: rule in chosen for rule in RULES}, _known(notices.split(), NOTICE_KINDS))
        self._choose(self.own.room_id, password)

    def _choose(self, key: str, password: str) -> None:
        self._text = self._reason = ""
        self._chosen = key
        before = self._room.ads if self._alive() else None
        self._job = (key, password, before, self._clock())
        self._asked_at = -float("inf")

    def _leave(self) -> None:
        self._job = None
        self._was_inside = False
        if self._room is not None:
            self._room.leave()

    # The work

    def _alive(self) -> bool:
        return self._room is not None and self._thread is not None and self._thread.is_alive()

    def _wanted(self) -> bool:
        """Whether Steam has to know about this player at all."""
        with self._lock:
            busy = self._room is not None and self._room.status in ("joining", "inside")
            return (self._open or self._job is not None or busy) and self._game_runs()

    def _sign_in(self, now: float) -> None:
        self._asked_at = now
        try:
            link = self._link()
        except OSError:
            self._job, self._text, self._reason = None, text("rooms.no_helper"), ""
            return
        blocks = self._blocks if self._blocks is not None else steam_blocks()
        self._stop = threading.Event()
        self._room = PeerRoom(link, self._player_name(), blocks=blocks)
        self._thread = self._launch(self._room)
        self._ask(now)

    def _launch(self, room: PeerRoom) -> threading.Thread:
        thread = threading.Thread(target=room.run, args=(self._stop, self._wanted), daemon=True)
        thread.start()
        return thread

    def tick(self) -> None:
        with self._lock:
            now, room = self._clock(), self._room
            if room is not None:
                inside = self._alive() and room.status == "inside"
                if self._was_inside and not inside:
                    self._say_end(room.error or "")
                self._was_inside = inside
                if room.error and (room.status == "failed" or room.status == "list" and self._job is None):
                    self._text, self._reason, room.error = room.error, room.error_reason or "", None
            if room is None or not self._alive():
                if room is not None:
                    if room.status == "failed":
                        self._job = None  # the player has to see why before it is tried again
                    else:
                        self._asked_at = -float("inf")
                    self._room = None
                if self._open or self._job is not None:
                    if not self._game_runs():
                        self._job, self._open = None, False
                    elif now - self._asked_at >= LIST_S:
                        self._sign_in(now)
                return
            if room.status == "inside":
                return
            if (self._open or self._job) and now - self._asked_at >= LIST_S and room.status in ("starting", "list"):
                self._ask(now)
            if self._job is not None and room.status == "list" and (
                    room.ads is not None and room.ads is not self._job[2] or now - self._job[3] >= FRESH_S):
                self._go(room)

    def _ask(self, now: float) -> None:
        assert self._room is not None
        self._asked_at = now
        self._room.refresh()

    def _go(self, room: PeerRoom) -> None:
        assert self._job is not None
        key, password, _, _ = self._job
        self._job = None
        ads = room.ads or []
        plan = RoomPlan.for_permanent(key) if permanent_room(key) else None
        if self.own.room_id and key == self.own.room_id:
            plan, password = self.own.plan(), self.own.password
        room.enter(find_room(ads, key), password, plan)

    def _say_end(self, why: str) -> None:
        if why:
            self._ended = {"id": time.time_ns() // 1_000_000, "text": why}

    @property
    def client(self) -> PeerClient | None:
        """The room the player is in, for ``MpSession``."""
        with self._lock:
            return self._room.client if self._alive() and self._room.status == "inside" else None

    @property
    def busy(self) -> bool:
        """Whether the player is in a room or on the way there."""
        with self._lock:
            return self._job is not None or self._alive() and self._room.status in ("joining", "inside")

    def close(self) -> None:
        """Leaves the room and signs out of Steam."""
        with self._lock:
            self._leave()
            self._open = False
            self._stop.set()
            thread = self._thread
        if thread is not None:
            thread.join(10.0)

    # To the game

    def payload(self) -> dict[str, Any]:
        """What the menu draws. Never a password, a Steam account or where to connect."""
        with self._lock:
            room, now = self._room if self._alive() else None, self._clock()
            status = room.status if room is not None else "failed" if self._text and self._open else "starting"
            if self._job is not None and status != "failed":
                status = "joining"
            result: dict[str, Any] = {"status": status, "ack": self._ack, "text": self._text, "reason": self._reason}
            if self._ended is not None:
                result["ended"] = self._ended
            if not self._open or status == "inside":
                return result
            ads = room.ads if room is not None else None
            if ads is None and not self._text and status == "list" and now - self._asked_at > PATIENCE_S:
                result["text"] = text("rooms.no_list")
            rows = room_rows(ads or [])[:MAX_ROWS]
            for row in rows:
                del row["rules"]
                if row["key"] == self.own.room_id:
                    row["own"] = True   # it is locked for the others; the menu does not ask the founder
            chosen = next((row["name"] for row in rows if row["key"] == self._chosen), "") or (
                self.own.name if self._chosen == self.own.room_id else "")
            return {**result, "loading": ads is None, "rows": rows, "chosen": chosen, "own": self.own.shown(),
                    "rules": _choices("rule", RULES), "notices": _choices("notice_kind", NOTICE_KINDS)}


def _known(values: Collection[Any], known: tuple[str, ...]) -> list[str]:
    return [name for name in known if name in values]


def _choices(prefix: str, names: tuple[str, ...]) -> list[dict[str, str]]:
    return [{"id": name, "name": text(f"{prefix}.{name}")} for name in names]


def _password(value: object) -> str:
    return value[:MAX_PASSWORD] if isinstance(value, str) else ""
