"""The program that is signed in to Steam while the player uses rooms over Steam.

Steam shows the game as running for as long as a signed-in process lives, so
this one is separate from the launcher and ends with the rooms. It knows nothing
about rooms and players: it keeps the list and carries messages. The launcher
talks to it through its input and output; when that breaks, it ends.

A frame is its length (4 bytes), a kind (1 byte) and the content. ``J`` is a
command or an event in JSON, ``D`` a message: account (8), reliable (1), data.

Sometimes one direction of a connection goes dead while the other works, and only a new
connection helps. So when a player is not heard for ``RENEW_S``, they are called again next to
the old connection, and the new one takes over in the middle of the talk: each side says how many
of the messages that must arrive it has got, and the other sends the rest. The launcher does not
hear of it. Who is silent for ten seconds is disconnected as before.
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
RENEW_S = 4.0  # in play the longest silence was 1.0 s; a call takes up to 3 s and has to be done within 10 s
RENEW_AGAIN_S = 15.0  # so that a bad network does not make one connection after another
ACK_S = 1.0
RENEW_PORT = 1  # the virtual port where only calls that go on with a connection come
# A message between two helpers. The rooms use only the lower half of the first byte.
_OWN = struct.Struct("<BBQ")
_OWN_KIND, _ACK, _RESUME = 0x10, 0, 1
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
        self.heard = self.acked_at = 0.0
        self.got = 0  # messages that must arrive, from the other side
        self.confirmed = 0  # of ours, the other side has got so many
        self.kept: deque[bytes] | None = deque()  # sent and not confirmed; None: too much, cannot be sent again
        self.kept_bytes = 0
        self.next: tuple[int, bool] | None = None  # the connection that is to take over, and whether we call
        self.called_at = float("-inf")
        self.old: int | None = None  # until the other side has moved to the new connection as well
        self.resuming = False  # it is not known yet what the other side has got

    def confirm(self, got: int) -> bool:
        if self.kept is None or not self.confirmed <= got <= self.confirmed + len(self.kept):
            return False
        for _ in range(got - self.confirmed):
            self.kept_bytes -= len(self.kept.popleft())
        self.confirmed = got
        return True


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
        self.renewals = -1  # the listen socket for calls that go on with a connection
        self.stepped = time.monotonic()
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
            self.renewals = steam.listen(RENEW_PORT)
            self.tell(event="ready", me=str(self.me))
            threading.Thread(target=self._read, daemon=True).start()
            while self.running:
                self.step()
                self.target.flush()
                time.sleep(STEP_S)
            if self.lobby:
                steam.leave_room(self.lobby)
            for link in self.links.values():
                self._close(link, linger=True)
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
            self._changed(connection, listen, state, account)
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
                self._take(account, link)
                self._flush(account, link)
        now = time.monotonic()
        late, self.stepped = now - self.stepped > 1.0, now  # this program stood, not the network
        for account, link in list(self.links.items()):
            if link.up:
                self._mind(account, link, now, late)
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
                self._close(link, linger=True)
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

    def _take(self, account: int, link: Link) -> None:
        """What has come over the connection in use."""
        for data, reliable in self.steam.take(link.connection):
            link.heard = time.monotonic()
            if len(data) == _OWN.size and data[0] == _OWN_KIND:
                _, what, got = _OWN.unpack(data)
                if what == _RESUME and not self._resume(account, link, got):
                    return
                if what == _ACK and not link.resuming:
                    link.confirm(got)
                continue
            link.got += reliable
            if len(data) <= MAX_FRAME - _DATA.size:
                write_data(self.target, account, data, True)

    def _mind(self, account: int, link: Link, now: float, late: bool) -> None:
        """Tells the other side what has come, and calls it again when nothing comes from it."""
        if late:
            link.heard = max(link.heard, now)
        if now - link.acked_at >= ACK_S and not link.resuming:
            link.acked_at = now
            self.steam.send(link.connection, _OWN.pack(_OWN_KIND, _ACK, link.got), st.SEND_UNRELIABLE)
        if (now - link.heard >= RENEW_S and now - link.called_at >= RENEW_AGAIN_S and link.next is None
                and link.kept is not None and self.online):
            link.called_at = now
            try:
                link.next = self.steam.connect(st.steam_identity(account), RENEW_PORT), True
            except st.SteamCallError:
                pass

    def _called_again(self, connection: int, account: int | None, link: Link | None) -> None:
        """The other side does not hear us and wants to go on over a new connection."""
        both = link is not None and link.next is not None and link.next[1]
        if (link is None or not link.up or link.resuming or link.kept is None or both and self.me < (account or 0)
                or self.steam.accept(connection) != 1):
            self.steam.close_connection(connection)
            return
        if link.next is not None:
            self.steam.close_connection(link.next[0])
        link.next = connection, False

    def _move(self, account: int, link: Link) -> None:
        """The new connection is here. What still comes over the old one is sent again over this one."""
        self._take(account, link)
        if self.links.get(account) is not link or link.next is None:
            return
        now, before = time.monotonic(), self.steam.connection_info(link.connection)
        link.old, link.connection, link.next = link.connection, link.next[0], None
        after = self.steam.connection_info(link.connection)
        # For the log of a test: which relays, never who.
        self.tell(event="renewed", silent=round(now - link.heard, 1), age=round(now - link.up_at),
                  relays=[getattr(info, name, 0) for info in (before, after) for name in ("pop_relay", "pop_remote")])
        link.resuming, link.up_at = True, now
        self.steam.send(link.connection, _OWN.pack(_OWN_KIND, _RESUME, link.got), st.SEND_RELIABLE)

    def _resume(self, account: int, link: Link, got: int) -> bool:
        """The other side is on the new connection, too, and says from where to go on."""
        if not link.resuming or not link.confirm(got):
            self._drop(account, link)
            return False
        link.resuming = False
        if link.old is not None:
            self.steam.close_connection(link.old)
            link.old = None
        link.waiting.extendleft(reversed(link.kept))
        link.waiting_bytes += link.kept_bytes
        link.kept.clear()
        link.kept_bytes = 0
        return True

    def _changed(self, connection: int, listen: int, state: int, account: int | None) -> None:
        link, incoming = self.links.get(account or 0), bool(listen)
        known = link is not None and link.connection == connection
        ended = state in (st.STATE_CLOSED_BY_PEER, st.STATE_PROBLEM_LOCALLY)
        if state == st.STATE_CONNECTING and listen == self.renewals:
            self._called_again(connection, account, link)
        elif link is not None and link.next is not None and link.next[0] == connection:
            if state == st.STATE_CONNECTED:
                if self._relayed(connection):
                    self._move(account, link)
                else:
                    self.tell(event="direct", peer=str(account))
                    self._drop(account, link)
            elif ended:
                self.steam.close_connection(connection)
                link.next = None
        elif link is not None and link.old == connection:
            if ended:
                self.steam.close_connection(connection)
                link.old = None
        elif state == st.STATE_CONNECTING and incoming:
            # Both sides may call at once; then the call of the lower number stays.
            if (not account or account == self.me or link is None and len(self.links) >= MAX_LINKS
                    or link is not None and link.ours and self.me < account and not self._old(link) or self.steam.accept(connection) != 1):
                self.steam.close_connection(connection)
                return
            replaces = link is not None and link.up
            if replaces:  # they called again, so the old connection is dead; "down" waits for the new one
                self._close(link)
            elif link is not None:
                self._drop(account, link)
            self.links[account] = Link(connection, False)
            self.links[account].replaces = replaces
        elif state == st.STATE_CONNECTED and known:
            if not self._relayed(connection):
                # Never let the other side see the address of this player.
                self.tell(event="direct", peer=str(account))
                self._drop(account, link)
                return
            if link.replaces:
                self.tell(event="down", peer=str(account))
            link.up, link.up_at = True, time.monotonic()
            link.heard = link.up_at
            self.steam.ask_name(account)
            self.names.pop(account, None)
            self._name(account, self.steam.name_of(account))
            self.tell(event="up", peer=str(account))
        elif ended:
            if known:
                if state == st.STATE_CLOSED_BY_PEER:
                    # The last message says why, for example that the player was blocked.
                    self._take(account, link)
                elif link.up:
                    info = self.steam.connection_info(connection)
                    self.tell(event="ended", reason=getattr(info, "end_reason", 0), silent=round(time.monotonic() - link.heard, 1),
                              relays=[getattr(info, name, 0) for name in ("pop_relay", "pop_remote")])
                if self.links.get(account) is link:
                    self._drop(account, link)
            else:
                self.steam.close_connection(connection)

    def _relayed(self, connection: int) -> bool:
        info = self.steam.connection_info(connection)
        return info is not None and bool(info.flags & st.FLAG_RELAYED)

    def _close(self, link: Link, linger: bool = False) -> None:
        self.steam.close_connection(link.connection, linger=linger)
        for other in (link.old, link.next and link.next[0]):
            if other is not None:
                self.steam.close_connection(other)

    def _old(self, link: Link) -> bool:
        """Connected for a while, so a new call does not mean that both sides called at once."""
        return link.up and time.monotonic() - link.up_at > 3.0

    def _drop(self, account: int, link: Link) -> None:
        self._close(link)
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
        while link.waiting and not link.resuming:
            result = self.steam.send(link.connection, link.waiting[0], st.SEND_RELIABLE)
            if result == _FULL:
                return
            if result != 1:
                self._drop(account, link)
                return
            data = link.waiting.popleft()
            link.waiting_bytes -= len(data)
            if link.kept is not None:
                link.kept.append(data)
                link.kept_bytes += len(data)
                if link.kept_bytes > MAX_BACKLOG:
                    link.kept = None  # they confirm nothing, so there is no going on with them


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
