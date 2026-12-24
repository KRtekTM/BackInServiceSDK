"""Poll the local telemetry bridge and print cab values."""

from __future__ import annotations

import time

from bis_telemetry.client import TelemetryClient


def main() -> None:
    client = TelemetryClient()
    while True:
        snapshot = client.read()
        train = snapshot.train
        print(
            f"connected={snapshot.connected} speed={train.speed} "
            f"limit={train.speed_limit} station={train.station_id} "
            f"doors L={train.left_door_open} R={train.right_door_open} dest={train.destination}"
        )
        time.sleep(0.2)


if __name__ == "__main__":
    main()
