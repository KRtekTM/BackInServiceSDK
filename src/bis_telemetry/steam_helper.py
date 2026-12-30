"""The program that is signed in to Steam while the player uses rooms over Steam.

Steam shows the game as running for as long as a signed-in process lives, so
this one is separate from the launcher and ends with the rooms. It knows nothing
about rooms and players: it keeps the list and carries messages. The launcher
talks to it through its input and output; when that breaks, it ends.

A frame is its length (4 bytes), a kind (1 byte) and the content. ``J`` is a
command or an event in JSON, ``D`` a message: account (8), reliable (1), data.
"""

from __future__ import annotations

import json
import os
import queue
import struct
import sys
import threading
import time
import traceback
from collections import deque
from typing import Any, BinaryIO

from . import steam_transport as st
from .i18n import text

MAX_FRAME = 600_000  # one message of Steam is at most 512 KiB
MAX_LINKS = 90
MAX_BACKLOG = 4_000_000
STEP_S = 0.005
QUIT_S = 0.4  # for the last words, for example why a player was sent away
_HEAD = struct.Struct("<IB")
_DATA = struct.Struct("<QB")
_FULL = 25  # EResult: the send buffer of the connection is full


def write_json(stream: BinaryIO, value: dict[str, Any]) -> None:
    body = json.dumps(value, ensure_ascii=False).encode("utf-8")
    stream.write(_HEAD.pack(len(body), ord("J")) + body)


def write_data(stream: BinaryIO, account: int, data: bytes, reliable: bool) -> None:
    stream.write(_HEAD.pack(_DATA.size + len(data), ord("D")) + _DATA.pack(account, reliable) + data)


def read_frame(stream: BinaryIO) -> dict[str, Any] | tuple[int, bytes, bool] | None:
    """The next command, event or message; ``None`` when the other side has ended."""
    head = _exactly(stream, _HEAD.size)
    if head is None:
        return None
    size, kind = _HEAD.unpack(head)
    if size > MAX_FRAME:
        return None
    body = _exactly(stream, size)
    if body is None:
        return None
    if kind == ord("J"):
        return json.loads(body)
    account, reliable = _DATA.unpack_from(body)
    return account, body[_DATA.size:], bool(reliable)


def _exactly(stream: BinaryIO, size: int) -> bytes | None:
    data = b""
    while len(data) < size:
        more = stream.read(size - len(data))
        if not more:
            return None
        data += more
    return data


class Link:
    def __init__(self, connection: int, ours: bool) -> None:
        self.connection = connection
        self.ours = ours
        self.up = False
        self.up_at = 0.0
        self.replaces = False
        self.waiting: deque[bytes] = deque()
        self.waiting_bytes = 0


class Helper:
    def __init__(self, steam: Any, source: BinaryIO, target: BinaryIO) -> None:
        self.steam = steam
        self.source, self.target = source, target
        self.commands: queue.SimpleQueue[Any] = queue.SimpleQueue()
        self.links: dict[int, Link] = {}
        self.me = 0
        self.lobby = 0
        self.advert: dict[str, str] | None = None
        self.creating = False
        self.running = True
        self.online = True
        self.next_check = 0.0
        self.names: dict[int, str] = {}

    def tell(self, **event: Any) -> None:
        write_json(self.target, event)

    def run(self) -> None:
        with self.steam as steam:
            steam.relay_only()
            self.me = st.steam_id_of(steam.own_identity()) or 0
            if not self.me:
                raise st.SteamUnavailable("no_account")
            steam.start_relay_network()
            steam.listen()
            self.tell(event="ready", me=str(self.me))
            threading.Thread(target=self._read, daemon=True).start()
            while self.running:
                self.step()
                self.target.flush()
                time.sleep(STEP_S)
            if self.lobby:
                steam.leave_room(self.lobby)
            for link in self.links.values():
                steam.close_connection(link.connection, linger=True)
            steam.wait(lambda: False, QUIT_S)

    def _read(self) -> None:
        try:
            while (frame := read_frame(self.source)) is not None:
                self.commands.put(frame)
        except (OSError, ValueError, struct.error):
            pass
        self.commands.put({"do": "quit"})  # the launcher has ended, maybe by an accident

    def step(self) -> None:
        self.steam.pump()
        events, self.steam.connection_events = self.steam.connection_events, []
        for connection, listen, state, account in events:
            self._changed(connection, bool(listen), state, account)
        while True:
            try:
                frame = self.commands.get_nowait()
            except queue.Empty:
                break
            if isinstance(frame, tuple):
                self._send(*frame)
            else:
                self._do(frame)
        for account, link in list(self.links.items()):
            if link.up:
                for data in self.steam.receive(link.connection):
                    if len(data) <= MAX_FRAME - _DATA.size:
                        write_data(self.target, account, data, True)
                self._flush(account, link)
        now = time.monotonic()
        if now >= self.next_check:
            self.next_check = now + 2.0
            online = bool(self.steam.logged_on())
            if online != self.online:
                self.online = online
                self.tell(event="online", value=online)
            self._name(self.me, self.steam.persona_name())
            for account, link in self.links.items():
                if link.up:
                    self._name(account, self.steam.name_of(account))

    def _name(self, account: int, name: str) -> None:
        """Tells what Steam calls a player; only Steam is asked, so nobody can use the name of another."""
        if name and self.names.get(account) != name:
            self.names[account] = name
            self.tell(event="name", peer=str(account), name=name)

    def _do(self, command: dict[str, Any]) -> None:
        do, peer = command.get("do"), int(command.get("peer") or 0)
        if do == "quit":
            self.running = False
        elif do == "connect":
            if peer and peer != self.me and peer not in self.links and len(self.links) < MAX_LINKS:
                try:
                    self.links[peer] = Link(self.steam.connect(st.steam_identity(peer)), True)
                except st.SteamCallError:
                    self.tell(event="down", peer=str(peer))
        elif do == "close":
            link = self.links.pop(peer, None)
            if link:
                self.steam.close_connection(link.connection, linger=True)
        elif do == "list":
            self.steam.list_rooms(lambda rooms: self.tell(event="rooms", rooms=rooms))
        elif do == "advertise":
            self.advert = {str(key): str(value) for key, value in command["data"].items()}
            # Whoever keeps the room says who that is. The names of players go from Steam to the
            # list and into the room and are kept nowhere: not in files, not in logs.
            self.advert["owner"] = "" if self.advert.get("permanent") else self.steam.persona_name()
            self._advertise()
        elif do == "withdraw":
            self.advert = None
            if self.lobby:
                self.steam.leave_room(self.lobby)
                self.lobby = 0

    def _advertise(self) -> None:
        if self.advert is None or self.creating:
            return
        if self.lobby:
            try:
                self.steam.update_room(self.lobby, self.advert)
            except st.SteamCallError:
                self.steam.leave_room(self.lobby)
                self.lobby = 0
                self.tell(event="ad", id=0)
            return
        self.creating = True
        wrote = self.advert

        def created(lobby: int | None) -> None:
            self.creating = False
            self.lobby = lobby or 0
            if self.lobby and self.advert is None:  # closed in the meantime
                self.steam.leave_room(self.lobby)
                self.lobby = 0
            elif self.lobby and self.advert != wrote:
                self._advertise()
            self.tell(event="ad", id=self.lobby)

        self.steam.create_room(wrote, created)

    def _changed(self, connection: int, incoming: bool, state: int, account: int | None) -> None:
        link = self.links.get(account or 0)
        known = link is not None and link.connection == connection
        if state == st.STATE_CONNECTING and incoming:
            # Both sides may call at once; then the call of the lower number stays.
            if (not account or account == self.me or link is None and len(self.links) >= MAX_LINKS
                    or link is not None and link.ours and self.me < account and not self._old(link) or self.steam.accept(connection) != 1):
                self.steam.close_connection(connection)
                return
            replaces = link is not None and link.up
            if replaces:  # they called again, so the old connection is dead; "down" waits for the new one
                self.steam.close_connection(link.connection)
            elif link is not None:
                self._drop(account, link)
            self.links[account] = Link(connection, False)
            self.links[account].replaces = replaces
        elif state == st.STATE_CONNECTED and known:
            info = self.steam.connection_info(connection)
            if info is None or not info.flags & st.FLAG_RELAYED:
                # Never let the other side see the address of this player.
                self.tell(event="direct", peer=str(account))
                self._drop(account, link)
                return
            if link.replaces:
                self.tell(event="down", peer=str(account))
            link.up, link.up_at = True, time.monotonic()
            self.steam.ask_name(account)
            self.names.pop(account, None)
            self._name(account, self.steam.name_of(account))
            self.tell(event="up", peer=str(account))
        elif state in (st.STATE_CLOSED_BY_PEER, st.STATE_PROBLEM_LOCALLY):
            if known:
                if state == st.STATE_CLOSED_BY_PEER:
                    # The last message says why, for example that the player was blocked.
                    for data in self.steam.receive(connection):
                        write_data(self.target, account, data, True)
                self._drop(account, link)
            else:
                self.steam.close_connection(connection)

    def _old(self, link: Link) -> bool:
        """Connected for a while, so a new call does not mean that both sides called at once."""
        return link.up and time.monotonic() - link.up_at > 3.0

    def _drop(self, account: int, link: Link) -> None:
        self.steam.close_connection(link.connection)
        if self.links.get(account) is link:
            del self.links[account]
        self.names.pop(account, None)
        self.tell(event="down", peer=str(account))

    def _send(self, account: int, data: bytes, reliable: bool) -> None:
        link = self.links.get(account)
        if link is None or not link.up:
            return
        if not reliable:
            if not link.waiting:  # a newer position comes in a moment
                self.steam.send(link.connection, data, st.SEND_UNRELIABLE)
            return
        link.waiting.append(data)
        link.waiting_bytes += len(data)
        self._flush(account, link)
        if link.waiting_bytes > MAX_BACKLOG:
            self._drop(account, link)

    def _flush(self, account: int, link: Link) -> None:
        while link.waiting:
            result = self.steam.send(link.connection, link.waiting[0], st.SEND_RELIABLE)
            if result == _FULL:
                return
            if result != 1:
                self._drop(account, link)
                return
            link.waiting_bytes -= len(link.waiting.popleft())


def _where(error: BaseException) -> str:
    """The kind of an error and where it was. Not its text, that could name a player."""
    number = getattr(error, "winerror", None) or getattr(error, "errno", None)
    steps = traceback.extract_tb(error.__traceback__)[-3:]
    return " ".join([type(error).__name__ + (f" {number}" if isinstance(number, int) else ""),
                     *(f"{os.path.basename(step.filename)}:{step.lineno}" for step in steps)])


def main() -> int:
    source, target = sys.stdin.buffer, sys.stdout.buffer
    # The library writes the number of the account to the error output.
    os.dup2(os.open(os.devnull, os.O_WRONLY), 2)
    try:
        Helper(st.SteamSession(), source, target).run()
    except st.SteamUnavailable as error:
        write_json(target, {"event": "failed", "code": error.code, "text": str(error)})
    except st.SteamCallError as error:
        write_json(target, {"event": "failed", "code": "steam", "text": text("steam.refused", error=error)})
    except Exception as error:
        try:
            write_json(target, {"event": "broken", "why": _where(error)})
            target.flush()
        except (OSError, ValueError):
            pass  # the launcher does not listen any more
        return 1
    try:
        target.flush()
    except OSError:
        return 1
    return 0


if __name__ == "__main__":
    # Not sys.exit: a thread still waits for the launcher and would hold the program.
    code = main()
    os._exit(code)
