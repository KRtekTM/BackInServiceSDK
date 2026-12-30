"""The item "SDK" in the main menu of the game: the dashboard and the update.

The game sends what was clicked in the telemetry stream, like for the rooms, and
gets back only states and numbers. Their wording is under "game.sdk" in the locales.
"""

from __future__ import annotations

import threading
import time
from typing import Any

from . import place, upgrade
from .game_rooms import OLD_COMMAND_S
from .updates import Release, tell_menu, version_of

DASHBOARD, UPDATE, FINISH = "dashboard", "update", "finish"
ACTIONS = (DASHBOARD, UPDATE, FINISH)


def _short(version: str | None) -> str | None:
    """Without the build of the game."""
    return version.partition(".")[2] if version_of(version) else None


class SdkMenu:
    def __init__(self, own_version: str, *, updatable: bool | None = None) -> None:
        self.own_version = own_version
        self.updatable = place.is_home() if updatable is None else updatable
        self._lock = threading.Lock()
        self._release: Release | None = None
        self._ack = 0
        self._asked: list[str] = []
        self._thread: threading.Thread | None = None
        self._percent = 0
        self._dashboard = ""
        self._error = "start" if self.updatable and upgrade.failed_version() else ""
        self.ready = upgrade.ready_version() if self.updatable else None
        self.restarting = False       # the player let the game close and start again
        self.tell()

    # From the game

    def hear(self, menu: Any) -> None:
        number = menu.get("id") if isinstance(menu, dict) else None
        if type(number) is not int or menu.get("do") not in ACTIONS:
            return
        with self._lock:
            if number <= self._ack or number / 1000 < time.time() - OLD_COMMAND_S:
                return
            self._ack = number
            self._asked.append(menu["do"])

    def asked(self) -> list[str]:
        """What to do, for the thread with the window. It answers with ``tell``."""
        with self._lock:
            asked, self._asked = self._asked, []
        return asked

    # What happened

    def offer(self, release: Release) -> None:
        self._release = release
        self.tell()

    @property
    def release(self) -> Release | None:
        return self._release

    @property
    def downloading(self) -> bool:
        return self._thread is not None and self._thread.is_alive()

    def download(self) -> bool:
        """Starts the download; False when there is nothing it could bring."""
        release = self._release
        if not self.updatable or release is None or not release.url or self.downloading or self.ready == release.version:
            return False
        self._error, self._percent = "", 0
        self._thread = threading.Thread(target=self._fetch, args=(release,), daemon=True)
        self._thread.start()
        return True

    def _fetch(self, release: Release) -> None:
        def progress(percent: int) -> None:
            if percent != self._percent:
                self._percent = percent
                self.tell(True)

        try:
            upgrade.fetch(release, progress)
        except Exception as error:  # noqa: BLE001
            self._error = error.code if isinstance(error, upgrade.UpgradeError) else "write"
        else:
            self.ready = release.version
        self.tell(False)

    def restart(self) -> None:
        if self.ready is not None:
            self.restarting = True
            self.tell()

    def failed(self, code: str) -> None:
        self.ready, self.restarting, self._error = None, False, code
        self.tell()

    def show_dashboard(self, url: str, *, failed: bool = False) -> None:
        self._dashboard = url
        self._error = "dashboard" if failed else "" if self._error == "dashboard" else self._error
        self.tell()

    # To the game

    def state(self, downloading: bool | None = None) -> dict[str, Any]:
        release = self._release
        if self.restarting:
            status = "restarting"
        elif self.downloading if downloading is None else downloading:
            status = "downloading"
        elif self.ready is not None:
            status = "ready"
        elif release is None:
            status = "current"
        else:
            status = "offer" if self.updatable and release.url else "website"
        new = self.ready or (release.version if release else None)
        return {"ack": self._ack, "version": _short(self.own_version), "new": _short(new), "status": status,
                "size_mb": round(release.size / 1_000_000) if release else 0, "percent": self._percent,
                "error": self._error, "dashboard": self._dashboard}

    def tell(self, downloading: bool | None = None) -> None:
        tell_menu(self.state(downloading))

    def close(self) -> None:
        tell_menu(None)
