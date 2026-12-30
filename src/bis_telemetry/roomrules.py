"""Who may be in a room: its name, password, player limit, kicked and blocked players.

Nothing here knows how the players are connected. The relay over TCP and a room
over Steam ask the same questions and give the same answers.
"""

from __future__ import annotations

import hashlib
import hmac
import json
import os
import secrets
import time
import uuid
from collections import deque
from collections.abc import Callable, Collection
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from .i18n import text as worded
from .model import _as_str
from .paths import sdk_home

MAX_PLAYERS = 35
MAX_ROOM_NAME = 40
MAX_PASSWORD = 64
KICK_S = 60.0
# Deriving the key takes a moment, so that guessing from an overheard proof does too.
PASSWORD_ROUNDS = 100_000
MAX_PASSWORD_ROUNDS = 1_000_000
WRONG_LIMIT, WRONG_WINDOW_S = 8, 60.0
MAX_BLOCKED = 500
MAX_REMEMBERED = 1000

# What a player may do with the others.
HOST, ADMIN = "host", "admin"

REFUSALS = frozenset(("password_needed", "wrong_password", "too_many_tries", "full", "blocked", "gone", "moving", "other_version", "id_taken"))


def clean_line(value: object, limit: int) -> str:
    text = value if isinstance(value, str) else ""
    # A character that does not print (or turns the writing round) could imitate another name.
    text = "".join(char if char.isprintable() else " " for char in text[:limit * 4])
    return " ".join(text.split())[:limit].strip()


def clean_room_name(value: object) -> str:
    return clean_line(value, MAX_ROOM_NAME)


def clean_limit(value: object) -> int | None:
    """The most players in a room, ``None`` when there is no limit."""
    if isinstance(value, str) and value.strip().isascii() and value.strip().isdigit():
        value = int(value)
    return value if type(value) is int and 1 <= value <= MAX_PLAYERS else None


def refusal_text(message: dict[str, Any], own_name: str = "") -> str:
    """What the player reads when a room does not let them in or sends them away."""
    reason = message.get("reason")
    if reason == "name_taken":
        return worded("refusal.name_taken", name=clean_line(message.get("name"), 48) or own_name)
    if reason == "kicked":
        seconds = message.get("seconds")
        wait = seconds if type(seconds) is int and 0 < seconds <= 3600 else int(KICK_S)
        return worded("refusal.kicked", seconds=wait)
    return worded(f"refusal.{reason}" if isinstance(reason, str) and reason in REFUSALS else "refusal.other")


def room_rights(players: list[dict[str, Any]], role: str | None, own_id: str | None) -> list[dict[str, Any]]:
    """What the person at this computer may do with whom; the relay has the last word."""
    return [{**player, "rights": []} if role is None or player.get("demo") or player.get("host") or player.get("self")
            or not player.get("player_id") or player["player_id"] == own_id
            else {**player, "rights": ["kick", "block"] if role == HOST else ["kick"]} for player in players]


def password_key(password: str, salt: bytes, rounds: int = PASSWORD_ROUNDS) -> bytes:
    return hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), salt, rounds)


def _proof(key: bytes, nonce: str, player_id: str) -> str:
    return hmac.new(key, f"bis-room:{nonce}:{player_id}".encode(), hashlib.sha256).hexdigest()


def answer_challenge(password: str, challenge: dict[str, Any], player_id: str) -> str | None:
    """Proves the password without sending it. ``None`` for a challenge that makes no sense."""
    rounds, nonce = challenge.get("rounds"), challenge.get("nonce")
    try:
        salt = bytes.fromhex(challenge.get("salt") or "")
    except (TypeError, ValueError):
        return None
    # The room is a stranger's: it must not keep this computer busy for hours.
    if (type(rounds) is not int or not 1 <= rounds <= MAX_PASSWORD_ROUNDS or not isinstance(nonce, str)
            or not 8 <= len(salt) <= 64 or not 16 <= len(nonce) <= 128):
        return None
    return _proof(password_key(password, salt, rounds), nonce, player_id)


def load_secret_id() -> str:
    """The number by which a relay can block this player. Only the relay ever sees it."""
    path = sdk_home() / "mp_secret_id.txt"
    try:
        existing = path.read_text(encoding="ascii").strip()
        if len(existing) == 64:
            return existing
    except (OSError, UnicodeError):
        pass
    secret = secrets.token_hex(32)
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(secret, encoding="ascii")
    except OSError:
        pass
    return secret


def tcp_key(secret_id: object, player_id: str) -> str:
    """Whom to block on a relay over TCP; an older SDK only has the public ID."""
    if isinstance(secret_id, str) and 32 <= len(secret_id) <= 128:
        return "secret:" + hashlib.sha256(f"bis-block:{secret_id}".encode()).hexdigest()
    return "player:" + player_id


@dataclass(frozen=True)
class Visitor:
    """A player at the door. ``key`` is what they cannot change by a new nickname."""

    player_id: str
    name: str
    key: str
    host: bool = False


class BlockList:
    """Blocked players. The nickname is for the reader, the key decides."""

    def __init__(self, path: Path | None = None) -> None:
        self._path = path
        self._items: dict[str, dict[str, Any]] = {}
        if path is not None:
            try:
                self.load(json.loads(path.read_text(encoding="utf-8")).get("blocked"))
            except (OSError, UnicodeError, ValueError, AttributeError):
                pass

    def load(self, items: object) -> None:
        for item in items[:MAX_BLOCKED] if isinstance(items, list) else []:
            if isinstance(item, dict) and isinstance(item.get("key"), str) and 0 < len(item["key"]) <= 200:
                self._items[item["key"]] = {"id": _as_str(item.get("id")) or uuid.uuid4().hex[:12],
                                            "name": clean_line(item.get("name"), 48) or worded("rooms.unknown_player")}

    def dump(self) -> list[dict[str, Any]]:
        return [{"key": key, **item} for key, item in self._items.items()]

    def shown(self) -> list[dict[str, Any]]:
        """For the reader: without the keys, a Steam account is never shown."""
        return [dict(item) for item in self._items.values()]

    def __contains__(self, key: object) -> bool:
        return key in self._items

    def add(self, key: str, name: str) -> None:
        self._items.pop(key, None)
        while len(self._items) >= MAX_BLOCKED:
            self._items.pop(next(iter(self._items)))
        self._items[key] = {"id": uuid.uuid4().hex[:12], "name": name}
        self._save()

    def remove(self, block_id: object) -> str | None:
        """The nickname of the player who may come again."""
        key = next((key for key, item in self._items.items() if item["id"] == block_id), None)
        if key is None:
            return None
        name = self._items.pop(key)["name"]
        self._save()
        return name

    def _save(self) -> None:
        if self._path is None:
            return
        try:
            self._path.parent.mkdir(parents=True, exist_ok=True)
            temporary = self._path.with_suffix(f".{os.getpid()}.tmp")
            temporary.write_text(json.dumps({"blocked": self.dump()}, ensure_ascii=False), encoding="utf-8")
            temporary.replace(self._path)
        except OSError:
            pass  # it still counts until the room is closed


def relay_blocks() -> BlockList:
    return BlockList(sdk_home() / "mp_blocked.json")


class RoomRules:
    """The door of one room. The caller holds the lock of the room."""

    def __init__(self, name: str = "", password: str = "", max_players: int | None = None,
                 blocks: BlockList | None = None, clock: Callable[[], float] = time.monotonic) -> None:
        self.name = clean_room_name(name)
        self.max_players = clean_limit(max_players)
        self.blocks = blocks if blocks is not None else BlockList()
        self._clock = clock
        self._salt = secrets.token_bytes(16)
        self._password_key = password_key(password, self._salt) if password else None
        self._kicked: dict[str, float] = {}
        self._wrong: dict[str, deque[float]] = {}

    @property
    def has_password(self) -> bool:
        return self._password_key is not None

    def info(self) -> dict[str, Any]:
        """What everybody in the room may know."""
        return {"name": self.name, "max_players": self.max_players, "password": self.has_password}

    def challenge(self) -> dict[str, Any]:
        """A new one for every connection: an overheard answer opens nothing."""
        return {"salt": self._salt.hex(), "rounds": PASSWORD_ROUNDS, "nonce": secrets.token_hex(16)}

    def refusal(self, visitor: Visitor, present: Collection[str], *, nonce: str | None = None,
                proof: object = None, source: str = "") -> dict[str, Any] | None:
        """Why the visitor stays outside, ``None`` when they may come in.

        ``present`` are the player IDs inside, ``source`` is where the
        connection comes from, for counting wrong passwords.
        """
        now = self._clock()
        if visitor.host:
            return None  # it is their room, also when it is full
        if visitor.key in self.blocks:
            return {"reason": "blocked"}
        left = self._kicked.get(visitor.key, 0.0) - now
        if left > 0:
            return {"reason": "kicked", "seconds": max(1, round(left))}
        if self._password_key is not None:
            wrong = self._wrong.get(source)
            while wrong and now - wrong[0] > WRONG_WINDOW_S:
                wrong.popleft()
            if wrong and len(wrong) >= WRONG_LIMIT:
                return {"reason": "too_many_tries"}
            if not proof:
                return {"reason": "password_needed"}
            expected = _proof(self._password_key, nonce or "", visitor.player_id)
            if not nonce or not isinstance(proof, str) or not hmac.compare_digest(expected.encode(), proof.encode("utf-8", "replace")):
                self._remember(self._wrong, source, wrong or deque()).append(now)
                return {"reason": "wrong_password"}
        if self.max_players is not None and visitor.player_id not in present and len(set(present)) >= self.max_players:
            return {"reason": "full"}
        return None

    def kicked(self) -> dict[str, int]:
        """Who still has to wait and how many seconds, for the next administrator."""
        now = self._clock()
        return {key: round(until - now) for key, until in self._kicked.items() if until - now >= 1}

    def expect_kicked(self, kicked: object) -> None:
        for key, seconds in (kicked.items() if isinstance(kicked, dict) else ()):
            if isinstance(key, str) and type(seconds) is int and 0 < seconds <= KICK_S:
                self._remember(self._kicked, key, self._clock() + seconds)

    def welcome_back(self, visitor: Visitor) -> bool:
        """Whether somebody who was inside may stay without the password."""
        return visitor.host or visitor.key not in self.blocks and self._kicked.get(visitor.key, 0.0) <= self._clock()

    @staticmethod
    def _remember(store: dict[str, Any], key: str, value: Any) -> Any:
        store.pop(key, None)
        while len(store) >= MAX_REMEMBERED:
            store.pop(next(iter(store)))
        store[key] = value
        return value

    def may(self, role: str | None, action: str, target: Visitor | None = None) -> bool:
        """The host kicks and blocks, the administrator of the room only kicks. Nobody sends the host away."""
        if target is not None and target.host:
            return False
        return role == HOST and action in ("kick", "block", "unblock") or role == ADMIN and action == "kick"

    def kick(self, visitor: Visitor) -> dict[str, Any]:
        self._remember(self._kicked, visitor.key, self._clock() + KICK_S)
        return {"reason": "kicked", "seconds": int(KICK_S)}

    def block(self, visitor: Visitor) -> dict[str, Any]:
        self.blocks.add(visitor.key, visitor.name)
        return {"reason": "blocked"}
