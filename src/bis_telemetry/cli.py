from __future__ import annotations

import argparse
import json
import socket
import sys
import time

from . import DEFAULT_HTTP_HOST, DEFAULT_HTTP_PORT, DEFAULT_UDP_PORT
from .paths import sdk_home, telemetry_file
from .server import TelemetryStore, serve
from .sources import FileSource, LiveSource, MockSource, UdpSource


def _make_source(args: argparse.Namespace):
    if args.source == "mock":
        return MockSource()
    if args.source == "live":
        return LiveSource()
    if args.source == "udp":
        return UdpSource(args.udp_host, args.udp_port)
    return FileSource()


def cmd_serve(args: argparse.Namespace) -> int:
    source = _make_source(args)
    store = TelemetryStore(source.read)
    store.start()
    httpd = serve(store, args.host, args.port)
    print(f"HTTP telemetry: http://{args.host}:{args.port}/telemetry", flush=True)
    print(f"Dashboard:      http://{args.host}:{args.port}/", flush=True)
    if args.source == "file":
        print(f"Watching file:  {telemetry_file()}", flush=True)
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
        httpd.shutdown()
    return 0


def cmd_watch(args: argparse.Namespace) -> int:
    source = _make_source(args)
    try:
        while True:
            snapshot = source.read()
            train = snapshot.train
            line = (
                f"{snapshot.source:5} connected={snapshot.connected} "
                f"speed={train.speed} limit={train.speed_limit} "
                f"station={train.station_id} doors L={train.left_door_open} R={train.right_door_open} "
                f"brake={train.braking} dest={train.destination}"
            )
            print(line, flush=True)
            if args.once:
                return 0
            time.sleep(args.interval)
    except KeyboardInterrupt:
        return 0


def cmd_dump(args: argparse.Namespace) -> int:
    source = _make_source(args)
    print(json.dumps(source.read().to_dict(), ensure_ascii=False, indent=2))
    return 0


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


def cmd_paths(_args: argparse.Namespace) -> int:
    print(f"home: {sdk_home()}")
    print(f"file: {telemetry_file()}")
    return 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="bis-telemetry",
        description="Read Back in Service telemetry for custom hardware.",
    )
    parser.add_argument("--source", choices=("file", "mock", "udp", "live"), default="file")
    parser.add_argument("--udp-host", default="127.0.0.1")
    parser.add_argument("--udp-port", type=int, default=DEFAULT_UDP_PORT)
    sub = parser.add_subparsers(dest="command", required=True)

    serve_p = sub.add_parser("serve", help="Serve HTTP JSON and a local dashboard")
    serve_p.add_argument("--host", default=DEFAULT_HTTP_HOST)
    serve_p.add_argument("--port", type=int, default=DEFAULT_HTTP_PORT)
    serve_p.set_defaults(func=cmd_serve)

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
    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    return args.func(args)


if __name__ == "__main__":
    sys.exit(main())
