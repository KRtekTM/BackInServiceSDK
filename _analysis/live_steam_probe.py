"""Try the Steam transport against the real Steam client. Prints no names or Steam IDs.

    python _analysis/live_steam_probe.py room | orphan | net [--relay-only] | hold SECONDS | licence APPID
"""

from __future__ import annotations

import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))

from bis_telemetry import steam_transport as st  # noqa: E402


def show(label: str, value: object) -> None:
    print(f"{time.strftime('%H:%M:%S')} {label}: {value}", flush=True)


def room() -> None:
    """The whole way the menu goes: the helper, a room of its own, the list and leaving."""
    from bis_telemetry.peer_room import PeerRoom, RoomPlan
    from bis_telemetry.room_list import permanent_rooms, room_rows
    from bis_telemetry.steam_link import SteamLink

    began = time.monotonic()
    link = SteamLink()
    mine = PeerRoom(link, "SDK test")

    def until(what: str, ready, seconds: float = 20.0) -> None:
        end = time.monotonic() + seconds
        while not ready() and time.monotonic() < end and mine.status != "failed":
            mine.step()
            link.wait(0.01)
        show(what, f"{bool(ready())} at {time.monotonic() - began:.1f} s" + (f", {mine.error}" if mine.error else ""))

    def listed() -> bool:
        return any(row["name"] == "SDK test" for row in room_rows(mine.ads or []))

    until("signed in", lambda: mine.status == "list")
    mine.refresh()
    until("list", lambda: mine.ads is not None)
    show("rooms of others", len(mine.ads or []))
    mine.enter([], plan=RoomPlan("SDK test", permanent_rooms()[0].rules, "secret", 5))
    until("room open", lambda: mine.status == "inside")
    until("room has a number", lambda: mine._ad_id)
    for _ in range(5):
        mine.ads = None
        mine.refresh()
        until("list again", lambda: mine.ads is not None)
        if listed():
            break
    show("in the list", [{key: row[key] for key in ("name", "password", "players", "max_players", "about", "compatible")}
                         for row in room_rows(mine.ads or []) if row["name"] == "SDK test"])
    mine.leave()
    until("left", lambda: mine.status == "list")
    mine.ads = None
    mine.refresh()
    until("list after leaving", lambda: mine.ads is not None)
    show("still listed", listed())
    ending = time.monotonic()
    link.stop()
    show("helper ended", f"after {time.monotonic() - ending:.1f} s, code {link._process.returncode}")


def orphan() -> None:
    """Stays signed in until somebody kills this program; the helper has to end, too."""
    from bis_telemetry.steam_link import SteamLink

    link = SteamLink()
    link.wait(20)
    show("signed in, helper", (link.poll()[0][0], link._process.pid))
    time.sleep(60)


def net(steam: st.SteamSession, relay_only: bool) -> None:
    for name in ("SEND_RATE_MIN", "SEND_RATE_MAX", "SEND_BUFFER_SIZE", "NAGLE_TIME", "MTU_PACKET_SIZE",
                 "RECV_BUFFER_SIZE", "RECV_BUFFER_MESSAGES", "RECV_MAX_MESSAGE_SIZE", "ICE_ENABLE"):
        try:
            show(name, steam.config_int(getattr(st, "CONFIG_" + name)))
        except st.SteamCallError as error:
            show(name, error)
    if relay_only:
        show("direct connections off", steam.set_config_int(st.CONFIG_ICE_ENABLE, 0))
    show("relay at start", steam.relay_status())
    steam.start_relay_network()
    began = time.monotonic()
    ready = steam.wait(lambda: steam.relay_status()["code"] == st.RELAY_READY, 30)
    show("relay ready", f"{ready} after {time.monotonic() - began:.1f} s, {steam.relay_status()}")
    listen = steam.listen(7)
    client = steam.connect(steam.own_identity(), 7)
    server = 0
    try:
        deadline = time.monotonic() + 15
        while time.monotonic() < deadline:
            steam.pump()
            for connection, socket, state, _ in steam.connection_events:
                show("event", ("incoming" if socket else "outgoing", state))
                if socket == listen and state == st.STATE_CONNECTING:
                    server = connection
                    show("accept", steam.accept(connection))
            steam.connection_events.clear()
            info = steam.connection_info(client)
            if info and info.state >= st.STATE_CONNECTED:
                break
            time.sleep(0.02)
        info = steam.connection_info(client)
        show("client", info and (info.state, info.end_reason, info.end_debug.decode("utf-8", "replace"), f"flags {info.flags:#x}"))
        if not (info and info.state == st.STATE_CONNECTED and server):
            return
        sent, delays = {}, []
        for number in range(100):
            sent[number] = time.perf_counter()
            result = steam.send(client, number.to_bytes(4, "big") + bytes(1000))
            if result != 1:
                show("send result", result)
            until = time.perf_counter() + 0.033
            while time.perf_counter() < until:
                steam.pump()
                for data in steam.receive(server):
                    delays.append((time.perf_counter() - sent[int.from_bytes(data[:4], "big")]) * 1000)
                time.sleep(0.001)
        show("1 kB at 30 per second", f"{len(delays)}/100 arrived, delay median {sorted(delays)[len(delays) // 2]:.1f} ms")
        status = steam.connection_status(client)
        show("status", status and {"ping_ms": status.ping_ms, "send_rate_bytes_s": status.send_rate_bytes_s})
    finally:
        steam.close_connection(client)
        if server:
            steam.close_connection(server)
        steam.close_listen(listen)
        steam.wait(lambda: False, 0.5)


def main(arguments: list[str]) -> int:
    what = arguments[0]
    if what in ("room", "orphan"):
        {"room": room, "orphan": orphan}[what]()
        return 0
    try:
        app_id = int(arguments[1]) if what == "licence" else st.GAME_STEAM_APP_ID
        with st.SteamSession(app_id=app_id) as steam:
            show("steam", "ready")
            if what == "net":
                net(steam, "--relay-only" in arguments)
            elif what == "hold":
                steam.wait(lambda: False, float(arguments[1]), 0.1)
        show("steam", "closed")
        return 0
    except st.SteamUnavailable as error:
        show(error.code, error)
        return 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
