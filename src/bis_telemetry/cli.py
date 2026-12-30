from __future__ import annotations

import argparse
import json
import os
import socket
import sys
import time

from . import DEFAULT_HTTP_HOST, DEFAULT_HTTP_PORT, DEFAULT_MP_HOST, DEFAULT_MP_PORT, DEFAULT_UDP_PORT
from .i18n import text
from .install import inspect_install, install_ue4ss, uninstall_ue4ss
from .mp import MpRelay, MpSession, StatusFeed
from .nickname import custom_player_name, default_player_name
from .ipc import telemetry_pipe_name
from .notices import DEFAULT_NOTICES, NOTICE_KINDS, parse_notices
from .loadcheck import check_loaded
from .paths import mp_remote_file, sdk_home
from .roomrules import MAX_PLAYERS, load_secret_id, relay_blocks
from .server import TelemetryStore, serve
from .sources import LiveSource, MockSource, UdpSource, Ue4ssSource


def notice_kinds(value: str) -> frozenset[str]:
    try:
        return parse_notices(value)
    except ValueError as exc:
        raise argparse.ArgumentTypeError(str(exc)) from exc


def _make_source(args: argparse.Namespace):
    if args.source == "mock":
        name = getattr(args, "name", "") or ""
        shift = float(sum(ord(ch) for ch in name) % 17)
        return MockSource(shift=shift)
    if args.source == "live":
        return LiveSource()
    if args.source == "udp":
        return UdpSource(args.udp_host, args.udp_port)
    return Ue4ssSource()


def cmd_serve(args: argparse.Namespace) -> int:
    source = _make_source(args)
    session = None
    reader = source.read
    mp_reader = None
    if args.mp or args.mp_demo:
        session = MpSession(
            source.read,
            name=default_player_name(args.name),
            relay_host=args.mp_host if args.mp else None,
            relay_port=args.mp_port if args.mp else None,
            demo=args.mp_demo,
            track_world=getattr(source, "world_on_spline", None),
            keep_name=custom_player_name(args.name) is not None,
            password=os.getenv("BIS_ROOM_PASSWORD") or "",
            secret_id=load_secret_id() if args.mp else None,
        )
        session.start()
        reader = session.latest
        mp_reader = session.mp_payload
    store = TelemetryStore(reader)
    store.start()
    httpd = serve(store, args.host, args.port, mp_reader=mp_reader,
                  room_actor=session.room_action if session else None)
    status_feed = None if session else StatusFeed(lambda: True, lambda: None)
    if status_feed:
        status_feed.start()
    print(f"HTTP telemetry: http://{args.host}:{args.port}/telemetry", flush=True)
    print(f"Dashboard:      http://{args.host}:{args.port}/", flush=True)
    if session:
        print(f"Multiplayer:    http://{args.host}:{args.port}/mp", flush=True)
        print(f"Ghost feed:     {os.getenv('BIS_MP_REMOTE_PIPE') or mp_remote_file()}", flush=True)
        if args.mp:
            print(f"Relay:          {args.mp_host}:{args.mp_port}", flush=True)
        if args.mp_demo:
            print("Demo peer:      enabled", flush=True)
    if args.source == "ue4ss":
        print(f"UE4SS pipe:     {telemetry_pipe_name()}", flush=True)
    if args.source == "live":
        print("Live source:    reading BackInService-Win64-Shipping.exe", flush=True)
        print("First snapshot can take several seconds while objects are located.", flush=True)
    try:
        while True:
            time.sleep(1)
    except KeyboardInterrupt:
        print("\nStopping.")
    finally:
        store.stop()
        if status_feed:
            status_feed.stop()
        if session:
            session.stop()
        if hasattr(source, "close"):
            source.close()
        httpd.shutdown()
    return 0


def cmd_mp_relay(args: argparse.Namespace) -> int:
    relay = MpRelay(
        args.host,
        args.port,
        disable_ai_trains=args.disable_ai_trains,
        train_collisions=args.train_collisions,
        tunnel_lights=args.tunnel_lights,
        ars_limits=not args.no_ars_limits,
        radio_chat=not args.no_radio_chat,
        shared_passengers=not args.no_shared_passengers,
        radio_actions=not args.no_radio_actions,
        buy_equipment=not args.free_equipment,
        notices=args.notices,
        name=args.room_name,
        password=os.getenv("BIS_ROOM_PASSWORD") or "",
        max_players=args.max_players,
        blocks=relay_blocks(),
    )
    relay.start()
    print(f"MP relay: tcp://{args.host}:{relay.port}", flush=True)
    try:
        while True:
            time.sleep(1)
    except KeyboardInterrupt:
        print("\nStopping.")
    finally:
        relay.stop()
    return 0


def _close_source(source) -> None:
    if hasattr(source, "close"):
        source.close()


def cmd_watch(args: argparse.Namespace) -> int:
    source = _make_source(args)
    try:
        while True:
            snapshot = source.read()
            train = snapshot.train
            line = (
                f"{snapshot.source:5} connected={snapshot.connected} "
                f"speed={train.speed} limit={train.speed_limit} next={train.next_speed_limit} "
                f"station={train.station_id} doors L={train.left_door_open} R={train.right_door_open} "
                f"brake={train.braking} dest={train.destination}"
            )
            print(line, flush=True)
            if args.once:
                return 0
            time.sleep(args.interval)
    except KeyboardInterrupt:
        return 0
    finally:
        _close_source(source)


def cmd_dump(args: argparse.Namespace) -> int:
    source = _make_source(args)
    try:
        print(json.dumps(source.read().to_dict(), ensure_ascii=False, indent=2))
        return 0
    finally:
        _close_source(source)


def cmd_udp_broadcast(args: argparse.Namespace) -> int:
    source = _make_source(args)
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    target = (args.udp_host, args.udp_port)
    print(f"Broadcasting telemetry to udp://{args.udp_host}:{args.udp_port}")
    try:
        while True:
            payload = json.dumps(source.read().to_dict(), ensure_ascii=False).encode("utf-8")
            sock.sendto(payload, target)
            time.sleep(args.interval)
    except KeyboardInterrupt:
        return 0
    finally:
        _close_source(source)


def cmd_paths(_args: argparse.Namespace) -> int:
    status = inspect_install()
    print(f"home: {sdk_home()}")
    print(f"telemetry pipe: {telemetry_pipe_name()}")
    print(f"mp ghost feed: {os.getenv('BIS_MP_REMOTE_PIPE') or mp_remote_file()}")
    print(f"game: {status.game_win64 or 'nenalezena'}")
    return 0


def cmd_launcher(_args: argparse.Namespace) -> int:
    from .launcher import run_launcher

    return run_launcher()


def cmd_install(args: argparse.Namespace) -> int:
    status = install_ue4ss(telemetry=args.telemetry, ghost=args.ghost)
    print(status.summary())
    return 0


def cmd_uninstall(_args: argparse.Namespace) -> int:
    status = uninstall_ue4ss()
    print(status.summary())
    return 0


def cmd_status(_args: argparse.Namespace) -> int:
    status = inspect_install()
    print(status.summary())
    print(f"game: {status.game_win64 or 'nenalezena'}")
    print(f"ue4ss: {status.ue4ss_installed}")
    print(f"ue4ss_current: {status.ue4ss_current}")
    print(f"missing_libraries: {', '.join(status.missing_libraries) or 'none'}")
    print(f"telemetry: {status.telemetry_mod}")
    print(f"telemetry_outdated: {status.telemetry_mod_outdated}")
    print(f"ghost: {status.ghost_mod}")
    print(f"ghost_outdated: {status.ghost_mod_outdated}")
    check = check_loaded(status)
    print(f"loaded_in_game: {check.loaded}")
    if check.reason:
        print(f"{check.headline}. {check.reason}")
    return 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="bis-telemetry",
        description=text("runtime.about"),
    )
    parser.add_argument("--source", choices=("ue4ss", "mock", "udp", "live"), default="live")
    parser.add_argument("--udp-host", default="127.0.0.1")
    parser.add_argument("--udp-port", type=int, default=DEFAULT_UDP_PORT)
    sub = parser.add_subparsers(dest="command", required=True)

    serve_p = sub.add_parser("serve", help="Serve HTTP JSON and a local dashboard")
    serve_p.add_argument("--host", default=DEFAULT_HTTP_HOST)
    serve_p.add_argument("--port", type=int, default=DEFAULT_HTTP_PORT)
    serve_p.add_argument("--mp", action="store_true", help="Join a multiplayer relay and publish local train state; the password of its room is in BIS_ROOM_PASSWORD")
    serve_p.add_argument("--mp-demo", action="store_true", help="Show a synthetic remote train on the dashboard")
    serve_p.add_argument("--mp-host", default=DEFAULT_MP_HOST)
    serve_p.add_argument("--mp-port", type=int, default=DEFAULT_MP_PORT)
    serve_p.add_argument("--name", default="")
    serve_p.set_defaults(func=cmd_serve)

    relay_p = sub.add_parser("mp-relay", help="Run the ghost-multiplayer relay")
    relay_p.add_argument("--host", default=DEFAULT_MP_HOST)
    relay_p.add_argument("--port", type=int, default=DEFAULT_MP_PORT)
    relay_p.add_argument("--disable-ai-trains", action="store_true",
                         help="Tell MP clients to mirror only driven player trains")
    relay_p.add_argument("--train-collisions", action="store_true",
                         help="Give rendered MP trains collision with the game world")
    relay_p.add_argument("--tunnel-lights", action="store_true",
                         help="Light the lamps in the tunnels for every player")
    relay_p.add_argument("--no-radio-chat", action="store_true",
                         help="Do not pass on what drivers write to the others by radio")
    relay_p.add_argument("--no-shared-passengers", action="store_true",
                         help="Let every player have their own people in the stations; with AI trains it is always so")
    relay_p.add_argument("--no-radio-actions", action="store_true",
                         help="Do not let the dispatcher do what players ask for by radio, nor the hand-held radio fire the fireworks")
    relay_p.add_argument("--free-equipment", action="store_true",
                         help="Give every player the marker, the spray can and the hand-held radio; otherwise the shop sells them")
    relay_p.add_argument("--no-ars-limits", action="store_true",
                         help="Let every player drive over the speed limit without the ARS stepping in")
    relay_p.add_argument("--notices", type=notice_kinds, default=DEFAULT_NOTICES, metavar="KINDS",
                         help="What players are told about on the screen: all, none, or a comma separated list of "
                              f"{', '.join(NOTICE_KINDS)} (default: all except messages)")
    relay_p.add_argument("--room-name", default="", help="Name of the room, shown to the players")
    relay_p.add_argument("--max-players", type=int, choices=range(1, MAX_PLAYERS + 1), metavar=f"1-{MAX_PLAYERS}",
                         help="Most players in the room (default: no limit); its password is in BIS_ROOM_PASSWORD")
    relay_p.set_defaults(func=cmd_mp_relay)

    watch_p = sub.add_parser("watch", help="Print a compact telemetry line")
    watch_p.add_argument("--interval", type=float, default=0.25)
    watch_p.add_argument("--once", action="store_true")
    watch_p.set_defaults(func=cmd_watch)

    dump_p = sub.add_parser("dump", help="Print one JSON snapshot")
    dump_p.set_defaults(func=cmd_dump)

    udp_p = sub.add_parser("broadcast", help="Rebroadcast snapshots over UDP")
    udp_p.add_argument("--interval", type=float, default=0.05)
    udp_p.set_defaults(func=cmd_udp_broadcast)

    paths_p = sub.add_parser("paths", help="Show telemetry file locations")
    paths_p.set_defaults(func=cmd_paths)

    launcher_p = sub.add_parser("launcher", help="Open the simple control window")
    launcher_p.set_defaults(func=cmd_launcher)

    install_p = sub.add_parser("install", help="Install UE4SS and selected mods into the game")
    install_p.add_argument("--telemetry", action="store_true", default=False)
    install_p.add_argument("--ghost", action="store_true", default=False)
    install_p.add_argument("--both", action="store_true", default=False)
    install_p.set_defaults(func=cmd_install)

    uninstall_p = sub.add_parser("uninstall", help="Remove SDK mods and UE4SS installed by this SDK")
    uninstall_p.set_defaults(func=cmd_uninstall)

    status_p = sub.add_parser("status", help="Show game and UE4SS install status")
    status_p.set_defaults(func=cmd_status)
    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    if args.command == "install":
        if args.both or (not args.telemetry and not args.ghost):
            args.telemetry = True
            args.ghost = True
    return args.func(args)


if __name__ == "__main__":
    sys.exit(main())
