from __future__ import annotations

from collections.abc import Callable
import os
import sys
import threading
import time
import tkinter as tk
import webbrowser
from pathlib import Path
from tkinter import messagebox, ttk

from . import (
    DEFAULT_HTTP_HOST,
    DEFAULT_HTTP_PORT,
    DEFAULT_MP_HOST,
    DEFAULT_MP_PORT,
    GAME_STEAM_BUILD,
    PROJECT_NAME,
    __version__,
)
from .firewall import FirewallState, allow_multiplayer, inspect_firewall, remove_multiplayer
from .install import (
    UE4SS_VERSION,
    VC_REDIST_URL,
    inspect_install,
    install_ue4ss,
    launch_game,
    uninstall_ue4ss,
    update_installed_mods,
)
from .live import find_shipping_pid
from .loadcheck import UNKNOWN, check_loaded
from .nickname import default_player_name, read_save_nickname
from .notices import DEFAULT_NOTICES, NOTICE_KINDS, NOTICE_LABELS
from .preferences import load_launcher_settings, save_launcher_settings
from .radio import GRAFFITI, LIGHTS
from .runtime import BridgeRuntime, fetch_json, port_open
from .tkkeys import fix_typing
from .updates import WEBSITE_URL, find_newer_version


def _windows_uses_dark_mode() -> bool | None:
    if sys.platform != "win32":
        return None
    try:
        import winreg

        with winreg.OpenKey(
            winreg.HKEY_CURRENT_USER,
            r"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize",
        ) as key:
            for name in ("AppsUseLightTheme", "SystemUsesLightTheme"):
                try:
                    uses_light_theme, _ = winreg.QueryValueEx(key, name)
                except OSError:
                    continue
                if uses_light_theme in (0, 1):
                    return uses_light_theme == 0
    except (ImportError, OSError):
        return None
    return None


def _application_icon_path() -> Path | None:
    roots: list[Path] = []
    configured_root = os.environ.get("BIS_SDK_ROOT")
    if configured_root:
        roots.append(Path(configured_root).expanduser())
    bundled_root = getattr(sys, "_MEIPASS", None)
    if bundled_root:
        roots.append(Path(bundled_root))
    if getattr(sys, "frozen", False):
        roots.append(Path(sys.executable).resolve().parent)
    roots.append(Path(__file__).resolve().parents[2])
    for root in roots:
        candidate = root / "misc" / "bis-sdk.ico"
        if candidate.is_file():
            return candidate
    return None


def parse_http_port(value: str) -> int:
    text = str(value).strip()
    try:
        port = int(text)
    except ValueError as exc:
        raise RuntimeError("Port musí být celé číslo.") from exc
    if not 1 <= port <= 65535:
        raise RuntimeError("Port musí být v rozsahu 1 až 65535.")
    return port


def parse_host(value: str, label: str) -> str:
    host = str(value).strip()
    if not host:
        raise RuntimeError(f"{label} nesmí být prázdná.")
    return host


class LauncherApp(tk.Tk):
    def __init__(self) -> None:
        super().__init__()
        self.title(PROJECT_NAME)
        self._icon_path = _application_icon_path()
        if self._icon_path is not None:
            try:
                self.iconbitmap(str(self._icon_path))
                self.iconbitmap(default=str(self._icon_path))
            except tk.TclError:
                pass
        self.resizable(True, False)
        self.runtime = BridgeRuntime()
        self.runtime.show_launcher(True)
        self.busy = False
        self._load_check = UNKNOWN
        self._install_opens_vc = False
        self._multiplayer_widget_states: dict[ttk.Widget, bool] = {}
        preferences = load_launcher_settings()
        self._preferences_save_after_id: str | None = None
        self.telemetry_var = tk.BooleanVar(value=preferences.get("telemetry_enabled", True))
        self.ghost_var = tk.BooleanVar(value=preferences.get("ghost_enabled", True))
        self.mp_var = tk.BooleanVar(value=False)
        self.demo_var = tk.BooleanVar(value=preferences.get("demo_enabled", False))
        self.disable_ai_trains_var = tk.BooleanVar(value=preferences.get("disable_ai_trains_enabled", False))
        self.train_collisions_var = tk.BooleanVar(value=preferences.get("train_collisions_enabled", False))
        self.tunnel_lights_var = tk.BooleanVar(value=preferences.get("tunnel_lights_enabled", False))
        self.ars_limits_var = tk.BooleanVar(value=preferences.get("ars_limits_enabled", True))
        self.radio_chat_var = tk.BooleanVar(value=preferences.get("radio_chat_enabled", True))
        self.shared_passengers_var = tk.BooleanVar(value=preferences.get("shared_passengers_enabled", True))
        self.radio_actions_var = tk.BooleanVar(value=preferences.get("radio_actions_enabled", True))
        self.buy_equipment_var = tk.BooleanVar(value=preferences.get("buy_equipment_enabled", True))
        self.notice_vars = {
            kind: tk.BooleanVar(value=preferences.get(f"notice_{kind}_enabled", kind in DEFAULT_NOTICES))
            for kind in NOTICE_KINDS
        }
        self.source_var = tk.StringVar(value=preferences.get("source", "auto"))
        self.name_var = tk.StringVar(value=preferences.get("player_name", default_player_name()))
        self.port_var = tk.StringVar(value=preferences.get("http_port", str(DEFAULT_HTTP_PORT)))
        self.relay_bind_var = tk.StringVar(value=preferences.get("relay_bind_host", "0.0.0.0"))
        self.relay_port_var = tk.StringVar(value=preferences.get("relay_port", str(DEFAULT_MP_PORT)))
        self.client_host_var = tk.StringVar(value=preferences.get("client_host", DEFAULT_MP_HOST))
        self.client_port_var = tk.StringVar(value=preferences.get("client_port", str(DEFAULT_MP_PORT)))
        self.status_var = tk.StringVar(value="Načítám stav…")
        self.game_var = tk.StringVar(value="Hra: …")
        self.game_folder_var = tk.StringVar(value="Složka hry: …")
        self.ue4ss_var = tk.StringVar(value="UE4SS: …")
        self.version_var = tk.StringVar(value=f"Hra build {GAME_STEAM_BUILD} · SDK {__version__}")
        self.mod_scripts_var = tk.StringVar(value="Kontroluji instalované skripty…")
        self.nick_var = tk.StringVar(value="Přezdívka: …")
        self.server_var = tk.StringVar(value="Telemetrický webserver: vypnutý")
        self.relay_var = tk.StringVar(value="Multiplayer relay: vypnutá")
        self.client_var = tk.StringVar(value="Multiplayer klient: nepřipojen")
        self._client_was_refused = False
        self._newer_version: str | None = None
        self._build()
        fix_typing(self)
        for variable in self._preference_variables():
            variable.trace_add("write", self._schedule_preferences_save)
        self._sync_controls()
        self.update_idletasks()
        width = max(980, self.winfo_reqwidth())
        height = self.winfo_reqheight()
        self.minsize(width, height)
        self.geometry(f"{width}x{height}")
        for variable in (self.mod_scripts_var, self.status_var):
            variable.trace_add("write", lambda *_args: self.after_idle(self._fit_height))
        self.protocol("WM_DELETE_WINDOW", self._on_close)
        self.after(200, self.refresh_status)
        threading.Thread(target=self._check_new_version, daemon=True).start()
        if sys.platform == "win32":
            self.after(1000, self._refresh_button_icon_theme)

    def _fit_height(self) -> None:
        """Make room for a longer message, there is no spare space for it."""
        self.update_idletasks()
        needed = self.winfo_reqheight()
        self.minsize(self.minsize()[0], needed)
        if self.winfo_height() < needed:
            self.geometry(f"{self.winfo_width()}x{needed}")

    def _build(self) -> None:
        icon_names = (
            "play",
            "stop",
            "install",
            "uninstall",
            "refresh",
            "dashboard",
            "network",
            "connect",
            "disconnect",
            "profile",
            "select",
            "check",
            "firewall",
        )
        self._icon_mode = "dark" if _windows_uses_dark_mode() is True else "light"
        self._button_icon_variants = {
            mode: {
                name: self._make_button_icon(name, color=color)
                for name in icon_names
            }
            for mode, color in (("light", "#536E82"), ("dark", "#D5E2EB"))
        }
        self._button_icons = self._button_icon_variants[self._icon_mode]
        self._icon_buttons: dict[ttk.Button, str] = {}
        root = ttk.Frame(self)
        root.pack(fill="both", expand=True)
        root.columnconfigure(0, weight=1)
        root.columnconfigure(1, weight=1)
        # The relay is as tall as the installation and the webserver together,
        # the client needs a single row: no group is stretched over empty space.
        root.rowconfigure(3, weight=1)

        header = ttk.Frame(root)
        header.grid(row=0, column=0, columnspan=2, sticky="ew", padx=14, pady=(12, 6))
        titles = ttk.Frame(header)
        titles.pack(side="left", fill="x", expand=True)
        ttk.Label(titles, text=PROJECT_NAME, font=("Segoe UI", 16, "bold")).pack(anchor="w")
        ttk.Label(titles, textvariable=self.version_var).pack(anchor="w")
        self.launch_btn = self._make_icon_button(
            header,
            "Spustit hru",
            "play",
            self._launch_game,
        )
        self.launch_btn.pack(side="right", padx=(12, 0))
        # Shown by _offer_new_version, only when there is something to download.
        self.update_btn = self._make_icon_button(
            header,
            "Stáhnout novou verzi",
            "install",
            self._open_website,
        )

        status = ttk.LabelFrame(root, text="Stav")
        status.grid(row=1, column=0, columnspan=2, sticky="ew", padx=14, pady=6)
        status.columnconfigure(0, weight=1)
        status.columnconfigure(1, weight=1)
        left_status = (self.game_var, self.ue4ss_var, self.nick_var)
        right_status = (self.server_var, self.relay_var, self.client_var)
        for index, variable in enumerate(left_status):
            ttk.Label(status, textvariable=variable).grid(row=index, column=0, sticky="w", padx=10, pady=2)
        for index, variable in enumerate(right_status):
            ttk.Label(status, textvariable=variable).grid(row=index, column=1, sticky="w", padx=10, pady=2)

        install = ttk.LabelFrame(root, text="Instalace do hry")
        install.grid(row=2, column=0, sticky="nsew", padx=(14, 7), pady=6)
        install.columnconfigure(0, weight=1)
        ttk.Label(install, textvariable=self.game_folder_var, wraplength=440).grid(
            row=0, column=0, sticky="w", padx=10, pady=(6, 2)
        )
        components = ttk.Frame(install)
        components.grid(row=1, column=0, sticky="w", padx=10, pady=2)
        ttk.Checkbutton(
            components, text="Telemetrie (čtení ze hry, stream v paměti)", variable=self.telemetry_var
        ).pack(side="left", padx=(0, 16))
        ttk.Checkbutton(components, text="Multiplayer ghost ve hře", variable=self.ghost_var).pack(side="left")
        ttk.Label(install, textvariable=self.mod_scripts_var, wraplength=440).grid(
            row=3, column=0, sticky="new", padx=10, pady=(4, 2)
        )
        buttons = ttk.Frame(install)
        buttons.grid(row=4, column=0, sticky="ew", padx=10, pady=8)
        self.install_btn = self._make_icon_button(
            buttons,
            "Nainstalovat UE4SS",
            "install",
            self._install,
        )
        self.install_btn.pack(side="left")
        self.uninstall_btn = self._make_icon_button(
            buttons,
            "Odinstalovat",
            "uninstall",
            self._uninstall,
        )
        self.uninstall_btn.pack(side="left", padx=8)
        self.firewall_btn = self._make_icon_button(
            buttons,
            "Povolit ve firewallu",
            "firewall",
            self._toggle_firewall,
        )
        self.firewall_btn.pack(side="left")

        server = ttk.LabelFrame(root, text="Telemetrický webserver a dashboard")
        server.grid(row=3, column=0, sticky="nsew", padx=(14, 7), pady=6)
        server.columnconfigure(0, weight=1)
        server.rowconfigure(3, weight=1)
        ttk.Label(server, text="Snímky zůstávají v paměti a jdou do prohlížeče přes HTTP.").grid(
            row=0, column=0, sticky="w", padx=10, pady=(6, 2)
        )
        source_row = ttk.Frame(server)
        source_row.grid(row=1, column=0, sticky="ew", padx=10, pady=4)
        ttk.Label(source_row, text="Zdroj dat").pack(side="left")
        source = ttk.Combobox(
            source_row,
            textvariable=self.source_var,
            values=("auto", "live", "ue4ss", "mock"),
            state="readonly",
            width=10,
        )
        source.pack(side="left", padx=8)
        self.source_box = source
        ttk.Label(source_row, text="Port").pack(side="left", padx=(8, 0))
        self.port_entry = ttk.Entry(source_row, textvariable=self.port_var, width=8)
        self.port_entry.pack(side="left", padx=8)
        ttk.Label(source_row, text="auto = UE4SS / live / mock").pack(side="left")
        server_btns = ttk.Frame(server)
        server_btns.grid(row=3, column=0, sticky="sew", padx=10, pady=8)
        self.server_btn = self._make_icon_button(
            server_btns,
            "Spustit telemetrický webserver",
            "play",
            self._toggle_server,
        )
        self.server_btn.pack(side="left")
        self.reload_btn = self._make_icon_button(
            server_btns,
            "Znovu načíst",
            "refresh",
            self._reload_server,
        )
        self.reload_btn.pack(side="left", padx=8)
        self.open_btn = self._make_icon_button(
            server_btns,
            "Otevřít dashboard",
            "dashboard",
            self._open_browser,
        )
        self.open_btn.pack(side="left")

        self.relay_group = ttk.LabelFrame(root, text="Multiplayer relay")
        self.relay_group.grid(row=2, column=1, rowspan=2, sticky="nsew", padx=(7, 14), pady=6)
        self.relay_group.columnconfigure(0, weight=1)
        self.relay_group.rowconfigure(8, weight=1)
        ttk.Label(self.relay_group, text="Společná místnost multiplayeru. Klienti se k ní připojí.").grid(
            row=0, column=0, sticky="w", padx=10, pady=(6, 2)
        )
        relay_row = ttk.Frame(self.relay_group)
        relay_row.grid(row=1, column=0, sticky="ew", padx=10, pady=4)
        ttk.Label(relay_row, text="Poslouchá na").pack(side="left")
        self.relay_bind_entry = ttk.Entry(relay_row, textvariable=self.relay_bind_var, width=14)
        self.relay_bind_entry.pack(side="left", padx=8)
        ttk.Label(relay_row, text="Port").pack(side="left")
        self.relay_port_entry = ttk.Entry(relay_row, textvariable=self.relay_port_var, width=8)
        self.relay_port_entry.pack(side="left", padx=8)
        ttk.Label(relay_row, text="0.0.0.0 = i z jiného počítače").pack(side="left")
        world_row = ttk.Frame(self.relay_group)
        world_row.grid(row=4, column=0, sticky="w", padx=10, pady=2)
        self.disable_ai_check = ttk.Checkbutton(
            world_row,
            text="Vypnout AI vlaky",
            variable=self.disable_ai_trains_var,
            command=self._offer_shared_passengers,
        )
        self.disable_ai_check.pack(side="left", padx=(0, 16))
        self.train_collisions_check = ttk.Checkbutton(
            world_row,
            text="Zapnout kolize souprav",
            variable=self.train_collisions_var,
        )
        self.train_collisions_check.pack(side="left", padx=(0, 16))
        self.tunnel_lights_check = ttk.Checkbutton(
            world_row,
            text="Rozsvítit tunely",
            variable=self.tunnel_lights_var,
            command=self._apply_tunnel_lights,
        )
        self.tunnel_lights_check.pack(side="left")
        drive_row = ttk.Frame(self.relay_group)
        drive_row.grid(row=5, column=0, sticky="w", padx=10, pady=2)
        self.ars_limits_check = ttk.Checkbutton(
            drive_row,
            text="Limity ARS",
            variable=self.ars_limits_var,
            command=self._apply_ars_limits,
        )
        self.ars_limits_check.pack(side="left", padx=(0, 16))
        self.shared_passengers_check = ttk.Checkbutton(
            drive_row,
            text="Společní cestující",
            variable=self.shared_passengers_var,
            command=self._apply_shared_passengers,
        )
        self.shared_passengers_check.pack(side="left", padx=(0, 16))
        self.buy_equipment_check = ttk.Checkbutton(
            drive_row,
            text="Osobní vybavení z obchodu",
            variable=self.buy_equipment_var,
            command=self._apply_buy_equipment,
        )
        self.buy_equipment_check.pack(side="left")
        radio_row = ttk.Frame(self.relay_group)
        radio_row.grid(row=6, column=0, sticky="w", padx=10, pady=2)
        self.radio_chat_check = ttk.Checkbutton(
            radio_row,
            text="Chat přes vysílačku",
            variable=self.radio_chat_var,
            command=self._apply_radio_chat,
        )
        self.radio_chat_check.pack(side="left", padx=(0, 16))
        self.radio_actions_check = ttk.Checkbutton(
            radio_row,
            text="Přímé interakce vysílačkou",
            variable=self.radio_actions_var,
            command=self._apply_radio_actions,
        )
        self.radio_actions_check.pack(side="left", padx=(0, 16))
        self.demo_check = ttk.Checkbutton(
            radio_row,
            text="Demo vlak",
            variable=self.demo_var,
        )
        self.demo_check.pack(side="left")
        notice_group = ttk.LabelFrame(self.relay_group, text="O čem informovat hráče ve hře")
        notice_group.grid(row=7, column=0, sticky="ew", padx=10, pady=(6, 0))
        last_row = (len(NOTICE_LABELS) - 1) // 2
        for index, (kind, label) in enumerate(NOTICE_LABELS.items()):
            ttk.Checkbutton(notice_group, text=label, variable=self.notice_vars[kind], command=self._apply_notices).grid(
                # Room below the last row, or its background covers the border.
                row=index // 2, column=index % 2, sticky="w", padx=8, pady=(0, 6 if index // 2 == last_row else 0)
            )
        relay_btns = ttk.Frame(self.relay_group)
        relay_btns.grid(row=8, column=0, sticky="sew", padx=10, pady=8)
        self.relay_btn = self._make_icon_button(
            relay_btns,
            "Spustit multiplayer relay",
            "network",
            self._toggle_relay,
        )
        self.relay_btn.pack(side="left")
        self.wash_btn = ttk.Button(relay_btns, text="Umýt místnost od graffiti", command=self._wash_graffiti, state="disabled")
        self.wash_btn.pack(side="left", padx=(8, 0))

        self.client_group = ttk.LabelFrame(root, text="Multiplayer klient")
        self.client_group.grid(row=4, column=0, columnspan=2, sticky="ew", padx=14, pady=6)
        self.client_group.columnconfigure(0, weight=1)
        ttk.Label(self.client_group, text="Připojí tohoto hráče k relay tady, nebo na jiném počítači.").grid(
            row=0, column=0, sticky="w", padx=10, pady=(6, 2)
        )
        client_row = ttk.Frame(self.client_group)
        client_row.grid(row=1, column=0, sticky="ew", padx=10, pady=(4, 8))
        ttk.Label(client_row, text="Adresa relay").pack(side="left")
        self.client_host_entry = ttk.Entry(client_row, textvariable=self.client_host_var, width=14)
        self.client_host_entry.pack(side="left", fill="x", expand=True, padx=8)
        ttk.Label(client_row, text="Port").pack(side="left")
        self.client_port_entry = ttk.Entry(client_row, textvariable=self.client_port_var, width=8)
        self.client_port_entry.pack(side="left", padx=8)
        ttk.Label(client_row, text="Přezdívka").pack(side="left", padx=(8, 0))
        self.name_entry = ttk.Entry(client_row, textvariable=self.name_var, width=18)
        self.name_entry.pack(side="left", fill="x", expand=True, padx=8)
        self.reload_name_btn = self._make_icon_button(
            client_row,
            "Načíst ze hry",
            "profile",
            self._reload_name,
        )
        self.reload_name_btn.pack(side="left")
        self.client_btn = self._make_icon_button(
            client_row,
            "Připojit klienta",
            "connect",
            self._toggle_client,
        )
        self.client_btn.pack(side="left", padx=(8, 0))

        footer = ttk.Frame(root)
        footer.grid(row=5, column=0, columnspan=2, sticky="ew", padx=14, pady=(4, 10))
        ttk.Label(footer, textvariable=self.status_var, wraplength=940).pack(anchor="w")

    def _make_icon_button(
        self,
        parent: tk.Misc,
        text: str,
        icon_name: str,
        command: Callable[[], object],
    ) -> ttk.Button:
        button = ttk.Button(
            parent,
            text=text,
            image=self._button_icons[icon_name],
            compound="left",
            command=command,
        )
        self._icon_buttons[button] = icon_name
        return button

    def _make_button_icon(self, name: str, *, color: str) -> tk.PhotoImage:
        size = 16
        pixels: set[tuple[int, int]] = set()

        def dot(x: int, y: int) -> None:
            if 0 <= x < size and 0 <= y < size:
                pixels.add((x, y))

        def line(x0: int, y0: int, x1: int, y1: int) -> None:
            dx = abs(x1 - x0)
            sx = 1 if x0 < x1 else -1
            dy = -abs(y1 - y0)
            sy = 1 if y0 < y1 else -1
            error = dx + dy
            while True:
                dot(x0, y0)
                if x0 == x1 and y0 == y1:
                    break
                doubled = 2 * error
                if doubled >= dy:
                    error += dy
                    x0 += sx
                if doubled <= dx:
                    error += dx
                    y0 += sy

        def rectangle(x0: int, y0: int, x1: int, y1: int, *, filled: bool = False) -> None:
            if filled:
                for y in range(y0, y1 + 1):
                    for x in range(x0, x1 + 1):
                        dot(x, y)
                return
            line(x0, y0, x1, y0)
            line(x1, y0, x1, y1)
            line(x1, y1, x0, y1)
            line(x0, y1, x0, y0)

        def circle(cx: int, cy: int, radius: int) -> None:
            outer = radius * radius
            inner = (radius - 1) * (radius - 1)
            for y in range(cy - radius, cy + radius + 1):
                for x in range(cx - radius, cx + radius + 1):
                    distance = (x - cx) ** 2 + (y - cy) ** 2
                    if inner <= distance <= outer:
                        dot(x, y)

        if name == "play":
            for y in range(3, 13):
                half_width = min(y - 3, 12 - y)
                for x in range(4, 5 + half_width * 2):
                    dot(x, y)
        elif name == "stop":
            rectangle(4, 4, 11, 11, filled=True)
        elif name == "install":
            line(8, 2, 8, 9)
            line(5, 6, 8, 9)
            line(8, 9, 11, 6)
            line(2, 11, 2, 14)
            line(2, 14, 13, 14)
            line(13, 14, 13, 11)
            line(2, 11, 5, 11)
            line(10, 11, 13, 11)
        elif name == "uninstall":
            line(3, 4, 12, 4)
            line(6, 2, 9, 2)
            line(6, 2, 6, 4)
            line(9, 2, 9, 4)
            line(4, 5, 5, 13)
            line(11, 5, 10, 13)
            line(5, 13, 10, 13)
            line(6, 7, 6, 11)
            line(8, 7, 8, 11)
            line(10, 7, 10, 11)
        elif name == "refresh":
            line(4, 4, 11, 4)
            line(11, 4, 11, 7)
            line(11, 4, 9, 2)
            line(11, 4, 13, 2)
            line(12, 11, 5, 11)
            line(5, 11, 5, 8)
            line(5, 11, 3, 13)
            line(5, 11, 7, 13)
        elif name == "dashboard":
            rectangle(2, 2, 13, 13)
            line(2, 5, 13, 5)
            line(4, 11, 6, 9)
            line(6, 9, 8, 10)
            line(8, 10, 11, 7)
            line(11, 7, 12, 7)
        elif name == "network":
            line(4, 4, 8, 8)
            line(12, 4, 8, 8)
            line(4, 12, 8, 8)
            line(12, 12, 8, 8)
            rectangle(1, 1, 5, 5)
            rectangle(10, 1, 14, 5)
            rectangle(1, 10, 5, 14)
            rectangle(10, 10, 14, 14)
            rectangle(7, 7, 9, 9, filled=True)
        elif name in {"connect", "disconnect"}:
            rectangle(4, 5, 10, 10)
            line(6, 2, 6, 5)
            line(9, 2, 9, 5)
            line(7, 10, 7, 13)
            line(7, 13, 10, 13)
            line(10, 13, 10, 11)
            if name == "connect":
                line(12, 8, 12, 12)
                line(10, 10, 14, 10)
            else:
                line(11, 8, 14, 11)
                line(14, 8, 11, 11)
        elif name == "profile":
            circle(7, 4, 2)
            line(3, 13, 3, 11)
            line(3, 11, 5, 9)
            line(5, 9, 9, 9)
            line(9, 9, 11, 11)
            line(11, 11, 11, 13)
            line(3, 13, 11, 13)
        elif name == "select":
            rectangle(2, 2, 6, 6)
            rectangle(2, 9, 6, 13)
            line(8, 4, 13, 4)
            line(8, 11, 13, 11)
            line(3, 4, 4, 5)
            line(4, 5, 6, 2)
            line(3, 11, 4, 12)
            line(4, 12, 6, 9)
        elif name == "check":
            line(3, 8, 6, 11)
            line(6, 11, 13, 4)
        elif name == "firewall":
            rectangle(2, 3, 13, 12)
            line(2, 6, 13, 6)
            line(2, 9, 13, 9)
            line(7, 3, 7, 6)
            line(4, 6, 4, 9)
            line(10, 6, 10, 9)
            line(7, 9, 7, 12)
        else:
            raise ValueError(f"Unknown launcher button icon: {name}")

        image = tk.PhotoImage(master=self, width=size, height=size)
        for x, y in pixels:
            image.put(color, to=(x, y))
        return image

    def _set_button_icon(self, button: ttk.Button, name: str) -> None:
        self._icon_buttons[button] = name
        button.configure(image=self._button_icons[name], compound="left")

    def _refresh_button_icon_theme(self) -> None:
        if not self.winfo_exists():
            return
        uses_dark_mode = _windows_uses_dark_mode()
        if uses_dark_mode is not None:
            mode = "dark" if uses_dark_mode else "light"
            if mode != self._icon_mode:
                self._icon_mode = mode
                self._button_icons = self._button_icon_variants[mode]
                for button, name in tuple(self._icon_buttons.items()):
                    button.configure(image=self._button_icons[name], compound="left")
        if sys.platform == "win32":
            self.after(1000, self._refresh_button_icon_theme)

    def set_busy(self, busy: bool, message: str | None = None) -> None:
        self.busy = busy
        self._sync_controls()
        if message:
            self.status_var.set(message)

    def _preference_variables(self) -> tuple[tk.Variable, ...]:
        return (
            self.telemetry_var,
            self.ghost_var,
            self.demo_var,
            self.disable_ai_trains_var,
            self.train_collisions_var,
            self.tunnel_lights_var,
            self.ars_limits_var,
            self.radio_chat_var,
            self.shared_passengers_var,
            self.radio_actions_var,
            self.buy_equipment_var,
            *self.notice_vars.values(),
            self.source_var,
            self.name_var,
            self.port_var,
            self.relay_bind_var,
            self.relay_port_var,
            self.client_host_var,
            self.client_port_var,
        )

    def _schedule_preferences_save(self, *_args) -> None:
        if self._preferences_save_after_id is not None:
            try:
                self.after_cancel(self._preferences_save_after_id)
            except tk.TclError:
                pass
        self._preferences_save_after_id = self.after(400, self._save_preferences)

    def _save_preferences(self) -> None:
        pending = self._preferences_save_after_id
        self._preferences_save_after_id = None
        if pending is not None:
            try:
                self.after_cancel(pending)
            except tk.TclError:
                pass
        try:
            save_launcher_settings(
                {
                    "telemetry_enabled": self.telemetry_var.get(),
                    "ghost_enabled": self.ghost_var.get(),
                    "demo_enabled": self.demo_var.get(),
                    "disable_ai_trains_enabled": self.disable_ai_trains_var.get(),
                    "train_collisions_enabled": self.train_collisions_var.get(),
                    "tunnel_lights_enabled": self.tunnel_lights_var.get(),
                    "ars_limits_enabled": self.ars_limits_var.get(),
                    "radio_chat_enabled": self.radio_chat_var.get(),
                    "shared_passengers_enabled": self.shared_passengers_var.get(),
                    "radio_actions_enabled": self.radio_actions_var.get(),
                    "buy_equipment_enabled": self.buy_equipment_var.get(),
                    **{f"notice_{kind}_enabled": var.get() for kind, var in self.notice_vars.items()},
                    "source": self.source_var.get(),
                    "player_name": self.name_var.get(),
                    "http_port": self.port_var.get(),
                    "relay_bind_host": self.relay_bind_var.get(),
                    "relay_port": self.relay_port_var.get(),
                    "client_host": self.client_host_var.get(),
                    "client_port": self.client_port_var.get(),
                }
            )
        except OSError as exc:
            self.status_var.set(f"Nastavení launcheru se nepodařilo uložit: {exc}")

    def _sync_controls(self, status=None) -> None:
        if status is None:
            try:
                status = inspect_install()
            except Exception:  # noqa: BLE001
                status = None
        game_running = bool(status and status.game_running) or find_shipping_pid() is not None
        game_ready = bool(status and status.game_found and not game_running)
        installed = bool(status and status.ue4ss_installed)
        telemetry_installed = bool(status and getattr(status, "telemetry_mod", False))
        ghost_installed = bool(status and getattr(status, "ghost_mod", False))
        stale_telemetry = telemetry_installed and getattr(status, "telemetry_mod_outdated", None) is True
        stale_ghost = ghost_installed and getattr(status, "ghost_mod_outdated", None) is True
        # A game with the SDK loaded proves that nothing is missing.
        missing_vc = bool(getattr(status, "missing_libraries", ())) and not self._load_check.loaded
        self._sync_mod_script_status(
            status,
            telemetry_installed=telemetry_installed,
            ghost_installed=ghost_installed,
            stale_telemetry=stale_telemetry,
            stale_ghost=stale_ghost,
        )

        telemetry_selected = self.telemetry_var.get()
        ghost_selected = self.ghost_var.get()
        missing_selected = (
            telemetry_selected and not telemetry_installed
        ) or (
            ghost_selected and not ghost_installed
        )
        removal_selected = (not telemetry_selected and telemetry_installed) or (not ghost_selected and ghost_installed)
        unknown_selected = (
            telemetry_selected
            and telemetry_installed
            and getattr(status, "telemetry_mod_outdated", None) is None
        ) or (
            ghost_selected
            and ghost_installed
            and getattr(status, "ghost_mod_outdated", None) is None
        )
        if not installed:
            install_button_text = "Nainstalovat UE4SS"
            install_button_icon = "install"
            install_action_available = telemetry_selected or ghost_selected
        elif stale_telemetry or stale_ghost:
            install_button_text = "Aktualizovat: " + self._mod_names(stale_telemetry, stale_ghost)
            install_button_icon = "refresh"
            install_action_available = True
        elif not telemetry_selected and not ghost_selected:
            install_button_text = "Vyber skript k instalaci"
            install_button_icon = "select"
            install_action_available = False
        elif missing_selected and removal_selected:
            install_button_text = "Upravit výběr skriptů"
            install_button_icon = "select"
            install_action_available = True
        elif missing_selected:
            install_button_text = "Doinstalovat: " + self._mod_names(
                telemetry_selected and not telemetry_installed,
                ghost_selected and not ghost_installed,
            )
            install_button_icon = "install"
            install_action_available = True
        elif removal_selected:
            install_button_text = "Upravit výběr skriptů"
            install_button_icon = "select"
            install_action_available = True
        elif getattr(status, "ue4ss_current", None) is False:
            install_button_text = "Přeinstalovat UE4SS"
            install_button_icon = "refresh"
            install_action_available = True
        elif unknown_selected:
            install_button_text = "Přeinstalovat vybrané skripty"
            install_button_icon = "refresh"
            install_action_available = True
        else:
            install_button_text = "Vybrané skripty jsou aktuální"
            install_button_icon = "check"
            install_action_available = False
        # Never in place of the installation: the check of the libraries may be
        # wrong and the player must not get stuck on it.
        nothing_else = installed and not (stale_telemetry or stale_ghost or missing_selected or removal_selected)
        self._install_opens_vc = missing_vc and (nothing_else or self._load_check.loaded is False)
        if self._install_opens_vc:
            install_button_text = "Stáhnout Visual C++"
            install_button_icon = "install"
        if missing_vc and self._load_check.loaded is not False:
            self.mod_scripts_var.set(
                "UE4SS chybí knihovna z Microsoft Visual C++. Stáhni ho, nainstaluj a spusť hru."
                if self._install_opens_vc
                else f"{self.mod_scripts_var.get()} Chybí i Microsoft Visual C++, launcher ti ho nabídne potom."
            )
        self.install_btn.configure(text=install_button_text)
        self._set_button_icon(self.install_btn, install_button_icon)
        self._set_multiplayer_groups_enabled(ghost_installed and not self.busy)
        self._lock_running_settings(multiplayer_enabled=ghost_installed and not self.busy)
        self._sync_firewall_button()
        if self.busy:
            for button in (
                self.install_btn,
                self.uninstall_btn,
                self.firewall_btn,
                self.server_btn,
                self.reload_btn,
                self.open_btn,
                self.launch_btn,
            ):
                button.configure(state="disabled")
            return
        self.launch_btn.configure(state="disabled" if game_running else "normal")
        self.open_btn.configure(state="normal")
        self.server_btn.configure(state="normal")
        self.firewall_btn.configure(state="normal")
        self.install_btn.configure(
            state="normal" if self._install_opens_vc or (game_ready and install_action_available) else "disabled"
        )
        self.uninstall_btn.configure(state="normal" if game_ready and installed else "disabled")
        self.reload_btn.configure(state="normal" if self.runtime.running else "disabled")
        self.server_btn.configure(
            text="Vypnout telemetrický webserver" if self.runtime.running else "Spustit telemetrický webserver"
        )
        self._set_button_icon(self.server_btn, "stop" if self.runtime.running else "play")
        self.relay_btn.configure(
            text="Vypnout multiplayer relay" if self.runtime.relay_running else "Spustit multiplayer relay"
        )
        self._set_button_icon(self.relay_btn, "stop" if self.runtime.relay_running else "network")
        self.wash_btn.configure(state="normal" if self.runtime.relay_running else "disabled")
        self.client_btn.configure(text="Odpojit klienta" if self.mp_var.get() else "Připojit klienta")
        self._set_button_icon(self.client_btn, "disconnect" if self.mp_var.get() else "connect")

    @staticmethod
    def _mod_names(telemetry: bool, ghost: bool) -> str:
        names = []
        if telemetry:
            names.append("telemetrie")
        if ghost:
            names.append("multiplayer")
        return " + ".join(names)

    def _sync_mod_script_status(
        self,
        status,
        *,
        telemetry_installed: bool,
        ghost_installed: bool,
        stale_telemetry: bool,
        stale_ghost: bool,
    ) -> None:
        if not status or not getattr(status, "game_found", False):
            self.mod_scripts_var.set("Stav instalovaných skriptů nelze zjistit bez nalezené hry.")
            return
        if not getattr(status, "ue4ss_installed", False):
            self.mod_scripts_var.set("UE4SS není nainstalované; výběr určí, které skripty se přidají.")
            return

        stale = self._mod_names(stale_telemetry, stale_ghost)
        missing = self._mod_names(not telemetry_installed, not ghost_installed)
        unknown = self._mod_names(
            telemetry_installed and getattr(status, "telemetry_mod_outdated", None) is None,
            ghost_installed and getattr(status, "ghost_mod_outdated", None) is None,
        )
        messages = []
        if self._load_check.loaded is False:
            self.mod_scripts_var.set(self._load_check.reason)
            return
        if stale:
            messages.append(f"Zastaralé skripty: {stale}.")
            if not getattr(status, "game_running", False):
                messages.append("Tlačítko aktualizuje pouze uvedené části.")
        if missing:
            messages.append(f"Chybí: {missing}.")
        if unknown:
            messages.append(f"Aktuálnost nelze ověřit: {unknown}.")
        if getattr(status, "ue4ss_current", None) is False:
            version = getattr(status, "ue4ss_version", None)
            messages.append(
                f"Ve hře je {f'UE4SS {version}' if version else 'jiná verze UE4SS'}, SDK potřebuje {UE4SS_VERSION}. "
                "Když ve hře SDK nevidíš, přeinstaluj ho."
            )
        if not messages:
            messages.append("Skripty telemetrie i multiplayeru jsou aktuální.")
        if getattr(status, "game_running", False):
            messages.append("Pro změny zavři hru.")
        self.mod_scripts_var.set(" ".join(messages))

    def _set_multiplayer_groups_enabled(self, enabled: bool) -> None:
        def update_tree(widget: ttk.Widget) -> None:
            try:
                state = widget.state()
            except tk.TclError:
                state = None
            if state is not None:
                if not enabled:
                    self._multiplayer_widget_states.setdefault(widget, "disabled" in state)
                    try:
                        widget.state(["disabled"])
                    except tk.TclError:
                        pass
                elif widget in self._multiplayer_widget_states:
                    was_disabled = self._multiplayer_widget_states.pop(widget)
                    try:
                        widget.state(["disabled"] if was_disabled else ["!disabled"])
                    except tk.TclError:
                        pass
            for child in widget.winfo_children():
                if isinstance(child, ttk.Widget):
                    update_tree(child)

        update_tree(self.relay_group)
        update_tree(self.client_group)

    def _lock_running_settings(self, *, multiplayer_enabled: bool) -> None:
        """Values read only at the start cannot be changed until it is stopped."""

        def lock(locked: bool, *widgets: ttk.Widget) -> None:
            for widget in widgets:
                widget.state(["disabled" if locked else "!disabled"])

        lock(self.runtime.running, self.source_box, self.port_entry)
        if not multiplayer_enabled:
            return  # both groups are disabled as a whole
        lock(
            self.runtime.relay_running,
            self.relay_bind_entry,
            self.relay_port_entry,
            self.disable_ai_check,
            self.train_collisions_check,
        )
        self._offer_shared_passengers()
        # The demo train is made by the webserver, not by the relay.
        lock(self.runtime.running, self.demo_check)
        lock(
            self.mp_var.get(),
            self.client_host_entry,
            self.client_port_entry,
            self.name_entry,
            self.reload_name_btn,
        )

    def _selected_port(self) -> int:
        return parse_http_port(self.port_var.get())

    def _dashboard_url(self) -> str:
        if self.runtime.running:
            return self.runtime.dashboard_url
        try:
            port = self._selected_port()
        except RuntimeError:
            port = DEFAULT_HTTP_PORT
        return f"http://{DEFAULT_HTTP_HOST}:{port}/"

    def refresh_status(self) -> None:
        self._offer_new_version()
        try:
            install_status = inspect_install()
            running = find_shipping_pid() is not None
            self._load_check = check_loaded(install_status)
            if install_status.game_found:
                if self._load_check.loaded is False:
                    self.game_var.set(self._load_check.headline)
                elif self._load_check.loaded and not (self.runtime.running or self.runtime.relay_running):
                    self.game_var.set("Hra: běží, SDK načtené. Zapni webserver nebo multiplayer.")
                elif self._load_check.loaded:
                    self.game_var.set("Hra: běží, SDK je v ní načtené")
                else:
                    self.game_var.set("Hra: běží" if running else "Hra: nalezena, teď neběží")
                self.game_folder_var.set(f"Složka hry: {install_status.game_root}")
            else:
                self.game_folder_var.set("Složka hry: nenašla se. Spusť hru přes Steam a SDK ji pozná.")
                self.game_var.set("Hra: složka Back in Service se nenašla")
            self.ue4ss_var.set(install_status.summary())
            try:
                watch_port = self.runtime.port if self.runtime.running else self._selected_port()
            except RuntimeError:
                watch_port = DEFAULT_HTTP_PORT
            live_name = None
            if self.runtime.running and self.runtime.store:
                live_name = self.runtime.store.latest().player_name
            elif port_open(DEFAULT_HTTP_HOST, watch_port):
                payload = fetch_json(f"http://{DEFAULT_HTTP_HOST}:{watch_port}/telemetry")
                if payload:
                    live_name = payload.get("player_name")
            save_name = read_save_nickname()
            nickname = live_name or save_name or self.name_var.get() or "—"
            if live_name:
                source = "telemetrie"
            elif save_name:
                source = "uložená hra"
            else:
                source = "nenalezena"
            if self.mp_var.get() and self.runtime.session is not None:
                used = self.runtime.session.name
                if used != nickname:
                    source = "vlastní" if source == "nenalezena" else f"vlastní, ve hře {nickname}"
                    nickname = used
            self.nick_var.set(f"Přezdívka: {nickname} ({source})")
            if self.runtime.running:
                self.server_var.set(
                    f"Telemetrický webserver: běží na {self.runtime.dashboard_url}  zdroj {self.runtime.source_name}"
                )
            elif port_open(DEFAULT_HTTP_HOST, watch_port):
                self.server_var.set(f"Telemetrický webserver: port {watch_port} už používá jiný proces")
            else:
                self.server_var.set("Telemetrický webserver: vypnutý")
            if self.runtime.relay_running and self.runtime.relay is not None:
                self.relay_var.set(
                    f"Multiplayer relay: běží na {self.runtime.relay.host}:{self.runtime.relay.port}"
                )
            else:
                self.relay_var.set("Multiplayer relay: vypnutá")
            refused = self.runtime.session.refused if self.runtime.session is not None else None
            if refused and self.mp_var.get():
                self._client_refused(refused)
            if self.runtime.session is not None:
                payload = self.runtime.session.mp_payload()
                if payload.get("relay_connected"):
                    self.client_var.set(
                        f"Multiplayer klient: připojen k {self.client_host_var.get().strip()}:{self.client_port_var.get().strip()}"
                    )
                elif self.mp_var.get():
                    relay_error = next(
                        (
                            str(note)[len("Relay: ") :]
                            for note in payload.get("notes") or []
                            if str(note).startswith("Relay: ")
                        ),
                        None,
                    )
                    client_status = "Multiplayer klient: čeká na relay"
                    if relay_error:
                        relay_error = relay_error.replace("\r", " ").replace("\n", " ")[:160]
                        client_status = f"{client_status} — {relay_error}"
                    self.client_var.set(client_status)
                elif self.demo_var.get():
                    self.client_var.set("Multiplayer klient: jen demo připojený vzdálený vlak")
                else:
                    self.client_var.set("Multiplayer klient: nepřipojen")
            else:
                self.client_var.set(
                    "Multiplayer klient: nepřipojen" + (" — přezdívka je obsazená" if self._client_was_refused else "")
                )
            self._sync_controls(install_status)
            self._show_requests()
            if not self.busy:
                self.status_var.set("Připraveno.")
        except Exception as exc:  # noqa: BLE001
            self.status_var.set(str(exc))
        self.after(1000, self.refresh_status)

    def _check_new_version(self) -> None:
        """Runs in its own thread, so it leaves the window to refresh_status."""
        self._newer_version = find_newer_version()

    def _offer_new_version(self) -> None:
        if self._newer_version is None or self.update_btn.winfo_manager():
            return
        self.version_var.set(f"{self.version_var.get()} · vyšla nová verze {self._newer_version}")
        self.update_btn.pack(side="right", padx=(12, 0))

    def _open_website(self) -> None:
        webbrowser.open(WEBSITE_URL)
        self.status_var.set(f"Otevírám {WEBSITE_URL}")

    def _reload_name(self) -> None:
        nickname = None
        if self.runtime.running and self.runtime.store:
            nickname = self.runtime.store.latest().player_name
        nickname = nickname or read_save_nickname()
        if nickname:
            self.name_var.set(nickname)
            self.status_var.set(f"Přezdívka načtena: {nickname}")
        else:
            self.status_var.set("Přezdívka se ve hře ani v uložené pozici nenašla.")

    def _run_bg(self, work, done_message: str) -> None:
        if self.busy:
            return
        self.set_busy(True, "Pracuji…")

        def worker() -> None:
            try:
                result = work()
            except Exception as exc:  # noqa: BLE001
                self.after(0, lambda: self._bg_fail(exc))
                return
            self.after(0, lambda: self._bg_done(done_message, result))

        threading.Thread(target=worker, daemon=True).start()

    def _bg_done(self, message: str, result) -> None:
        self.set_busy(False)
        extra = ""
        if hasattr(result, "summary"):
            extra = " " + result.summary()
        self.status_var.set(message + extra)

    def _bg_fail(self, exc: Exception) -> None:
        self.set_busy(False)
        self.status_var.set(str(exc))
        messagebox.showerror(PROJECT_NAME, str(exc), parent=self)

    def _install(self) -> None:
        if self._install_opens_vc:
            webbrowser.open(VC_REDIST_URL)
            self.status_var.set(f"Otevírám {VC_REDIST_URL}")
            return
        status = inspect_install()
        stale_telemetry = bool(
            status.telemetry_mod and status.telemetry_mod_outdated is True
        )
        stale_ghost = bool(status.ghost_mod and status.ghost_mod_outdated is True)
        if status.ue4ss_installed and (stale_telemetry or stale_ghost):
            self._run_bg(
                lambda: update_installed_mods(telemetry=stale_telemetry, ghost=stale_ghost),
                "Aktualizace skriptů hotová.",
            )
            return
        telemetry = self.telemetry_var.get()
        ghost = self.ghost_var.get()
        scripts_match = status.telemetry_mod == telemetry and status.ghost_mod == ghost
        if status.ue4ss_installed and status.ue4ss_current is False and scripts_match:
            if messagebox.askokcancel(
                "Přeinstalovat UE4SS",
                f"Nahradit UE4SS ve hře verzí {UE4SS_VERSION}, se kterou je SDK odzkoušené?\n\n"
                "Původní UE4SS zůstane vedle ve složce ue4ss-puvodni s datem. "
                "Tvoje ostatní Lua mody se převezmou, mody s DLL zůstanou jen v té složce.",
                parent=self,
            ):
                self._run_bg(
                    lambda: install_ue4ss(telemetry=telemetry, ghost=ghost, replace_ue4ss=True),
                    "UE4SS je přeinstalované.",
                )
            return
        self._run_bg(
            lambda: install_ue4ss(telemetry=telemetry, ghost=ghost),
            "Instalace nebo změna výběru skriptů hotová.",
        )

    def _uninstall(self) -> None:
        if not messagebox.askyesno("Odinstalovat", "Odebrat UE4SS a naše módy ze složky hry?", parent=self):
            return
        self._run_bg(lambda: uninstall_ue4ss(), "Odinstalace hotová.")

    def _firewall_state(self) -> FirewallState:
        return inspect_firewall(
            parse_http_port(self.relay_port_var.get()),
            parse_http_port(self.client_port_var.get()),
        )

    def _sync_firewall_button(self) -> None:
        try:
            rules = self._firewall_state().rules
        except RuntimeError:  # a port being typed
            return
        text, icon = {
            "missing": ("Povolit ve firewallu", "firewall"),
            "outdated": ("Upravit firewall", "refresh"),
            "ready": ("Odebrat z firewallu", "uninstall"),
        }[rules]
        self.firewall_btn.configure(text=text)
        self._set_button_icon(self.firewall_btn, icon)

    def _toggle_firewall(self) -> None:
        try:
            state = self._firewall_state()
            relay_port = parse_http_port(self.relay_port_var.get())
            client_port = parse_http_port(self.client_port_var.get())
        except RuntimeError as exc:
            messagebox.showerror("Windows Firewall", str(exc), parent=self)
            self.status_var.set(str(exc))
            return
        window = int(self.wm_frame(), 16)
        if state.rules == "ready":
            if messagebox.askokcancel(
                "Windows Firewall",
                "Odebrat pravidla SDK pro multiplayer relay a klienta? Windows si řekne o práva správce.",
                parent=self,
            ):
                self._run_bg(lambda: remove_multiplayer(window=window), "Hotovo.")
            return
        if not messagebox.askokcancel(
            "Windows Firewall",
            "Vytvořit pravidla pro Python, ve kterém SDK běží?\n\n"
            f"• Relay: příchozí spojení, TCP port {relay_port}\n"
            f"• Klient: odchozí spojení, TCP port {client_port}\n\n"
            "Platí v soukromé i veřejné síti. Dashboard pravidlo nepotřebuje, běží jen na tomhle počítači. "
            "Windows si řekne o práva správce.",
            parent=self,
        ):
            return
        unblock: tuple[str, ...] = ()
        if state.blocking:
            answer = messagebox.askyesnocancel(
                "Windows Firewall",
                "Windows teď příchozí spojení pro Python blokuje jiným pravidlem a to má přednost. "
                "Ostatní hráči se k tvojí relay nemusí připojit.\n\n"
                "Vypnout i tohle blokování? Ostatní porty Pythonu tím SDK nepovolí.",
                parent=self,
            )
            if answer is None:
                return
            if answer:
                unblock = state.blocking
        self._run_bg(
            lambda: allow_multiplayer(relay_port, client_port, unblock=unblock, window=window),
            "Hotovo.",
        )

    def _launch_game(self) -> None:
        if find_shipping_pid() is not None:
            self.launch_btn.configure(state="disabled")
            self.status_var.set("Hra už běží.")
            return
        try:
            target = launch_game()
        except Exception as exc:  # noqa: BLE001
            messagebox.showerror("Hra", str(exc), parent=self)
            self.status_var.set(str(exc))
            return
        self.status_var.set(f"Spouštím hru: {target}")

    def _server_kwargs(self) -> dict:
        return {
            "source": self.source_var.get(),
            "port": self._selected_port(),
            "multiplayer": self.mp_var.get(),
            "demo": self.demo_var.get(),
            "name": self.name_var.get(),
            "start_relay": False,
            "relay_host": parse_host(self.client_host_var.get(), "Adresa relay"),
            "relay_port": parse_http_port(self.client_port_var.get()),
        }

    def _toggle_relay(self) -> None:
        if self.runtime.relay_running:
            self._stop_relay()
        else:
            self._start_relay()
        self._sync_controls()

    def _selected_notices(self) -> set[str]:
        return {kind for kind, var in self.notice_vars.items() if var.get()}

    def _apply_notices(self) -> None:
        """A running relay follows the choice at once."""
        if self.runtime.relay_running and self.runtime.relay is not None:
            self.runtime.relay.set_notices(self._selected_notices())

    def _apply_tunnel_lights(self) -> None:
        if self.runtime.relay_running and self.runtime.relay is not None:
            self.runtime.relay.set_tunnel_lights(self.tunnel_lights_var.get())

    def _apply_ars_limits(self) -> None:
        if self.runtime.relay_running and self.runtime.relay is not None:
            self.runtime.relay.set_ars_limits(self.ars_limits_var.get())

    def _apply_radio_chat(self) -> None:
        if self.runtime.relay_running and self.runtime.relay is not None:
            self.runtime.relay.set_radio_chat(self.radio_chat_var.get())

    def _apply_radio_actions(self) -> None:
        if self.runtime.relay_running and self.runtime.relay is not None:
            self.runtime.relay.set_radio_actions(self.radio_actions_var.get())

    def _apply_buy_equipment(self) -> None:
        if self.runtime.relay_running and self.runtime.relay is not None:
            self.runtime.relay.set_buy_equipment(self.buy_equipment_var.get())

    def _offer_shared_passengers(self) -> None:
        """AI trains are different in every game and would take the shared people away."""
        self.shared_passengers_check.state(["!disabled" if self.disable_ai_trains_var.get() else "disabled"])

    def _apply_shared_passengers(self) -> None:
        if self.runtime.relay_running and self.runtime.relay is not None:
            self.runtime.relay.set_shared_passengers(self.shared_passengers_var.get())

    def _show_requests(self) -> None:
        """Who asks by radio for what only this window can do."""
        running = self.runtime.relay_running and self.runtime.relay is not None
        asked = self.runtime.relay.radio_requests() if running else {}
        # A player may have switched the tunnels with the hand-held radio.
        if running and self.runtime.relay.tunnel_lights != self.tunnel_lights_var.get():
            self.tunnel_lights_var.set(self.runtime.relay.tunnel_lights)

        def text(label: str, request: str, room: int) -> str:
            name = asked.get(request)
            return f"{label} (prosí {name if len(name) <= room else name[:room - 1] + '…'})" if name else label

        self.tunnel_lights_check.configure(text=text("Rozsvítit tunely", LIGHTS, 9))
        self.wash_btn.configure(text=text("Umýt graffiti", GRAFFITI, 16) if GRAFFITI in asked else "Umýt místnost od graffiti")

    def _wash_graffiti(self) -> None:
        if self.runtime.relay_running and self.runtime.relay is not None:
            count = self.runtime.relay.wash_graffiti()
            self.status_var.set(f"Místnost je umytá, zmizelo graffiti: {count}." if count else "V místnosti žádné graffiti není.")

    def _start_relay(self) -> None:
        try:
            host = parse_host(self.relay_bind_var.get(), "Adresa relay")
            port = parse_http_port(self.relay_port_var.get())
            self.runtime.start_relay(
                host,
                port,
                disable_ai_trains=self.disable_ai_trains_var.get(),
                train_collisions=self.train_collisions_var.get(),
                tunnel_lights=self.tunnel_lights_var.get(),
                ars_limits=self.ars_limits_var.get(),
                radio_chat=self.radio_chat_var.get(),
                shared_passengers=self.shared_passengers_var.get(),
                radio_actions=self.radio_actions_var.get(),
                buy_equipment=self.buy_equipment_var.get(),
                notices=self._selected_notices(),
            )
        except Exception as exc:  # noqa: BLE001
            messagebox.showerror("Multiplayer relay", str(exc), parent=self)
            self.status_var.set(str(exc))
            return
        self.status_var.set(f"Multiplayer relay běží na {host}:{port}.")

    def _stop_relay(self) -> None:
        if not self.runtime.relay_running:
            self.status_var.set("Multiplayer relay tohoto okna neběží.")
            return
        self.runtime.stop_relay()
        self.status_var.set("Multiplayer relay je vypnutá.")

    def _toggle_client(self) -> None:
        if self.mp_var.get():
            self._disconnect_client()
        else:
            self._connect_client()
        self._sync_controls()

    def _client_refused(self, reason: str) -> None:
        """Opens the fields for a correction, the webserver goes on alone."""
        self._disconnect_client()
        self._client_was_refused = True
        # Not from here: the window would wait for the answer.
        self.after(0, lambda: messagebox.showerror("Multiplayer klient", reason, parent=self))

    def _connect_client(self) -> None:
        self._client_was_refused = False
        self.mp_var.set(True)
        started = self._reload_server() if self.runtime.running else self._start_server()
        if not started:
            self.mp_var.set(False)  # leaves the address open for a correction
            return
        self.status_var.set(
            f"Klient se připojuje k {self.client_host_var.get().strip()}:{self.client_port_var.get().strip()}."
        )

    def _disconnect_client(self) -> None:
        if not self.mp_var.get():
            self.status_var.set("Klient tohoto okna není připojený.")
            return
        self.mp_var.set(False)
        if self.runtime.running:
            self._reload_server()
            if self.runtime.running:
                self.status_var.set("Klient je odpojený.")
            return
        self.status_var.set("Klient je odpojený.")

    def _toggle_server(self) -> None:
        if self.runtime.running:
            self._stop_server()
        else:
            self._start_server()
        self._sync_controls()

    def _start_server(self) -> bool:
        try:
            kind = self.runtime.start(**self._server_kwargs())
        except Exception as exc:  # noqa: BLE001
            messagebox.showerror("Telemetrický webserver", str(exc), parent=self)
            self.status_var.set(str(exc))
            return False
        self.status_var.set(f"Telemetrický webserver běží na {self.runtime.dashboard_url}, zdroj {kind}.")
        return True

    def _reload_server(self) -> bool:
        try:
            kwargs = self._server_kwargs()
        except Exception as exc:  # noqa: BLE001
            messagebox.showerror("Telemetrický webserver", str(exc), parent=self)
            self.status_var.set(str(exc))
            return False
        if self.runtime.running:
            self.runtime.stop()
            time.sleep(0.15)
        last_error: Exception | None = None
        for _attempt in range(8):
            try:
                kind = self.runtime.start(**kwargs)
                self.status_var.set(
                    f"Telemetrický webserver znovu načten na {self.runtime.dashboard_url}, zdroj {kind}."
                )
                return True
            except Exception as exc:  # noqa: BLE001
                last_error = exc
                time.sleep(0.1)
        messagebox.showerror("Telemetrický webserver", str(last_error), parent=self)
        self.status_var.set(str(last_error))
        self.mp_var.set(False)  # the client ran inside the webserver
        return False

    def _stop_server(self) -> None:
        if not self.runtime.running:
            self.status_var.set("Telemetrický webserver tohoto okna neběží.")
            return
        self.runtime.stop()
        self.mp_var.set(False)
        self.status_var.set("Telemetrický webserver je vypnutý.")

    def _open_browser(self) -> None:
        url = self._dashboard_url()
        try:
            port = self.runtime.port if self.runtime.running else self._selected_port()
        except RuntimeError as exc:
            messagebox.showerror("Telemetrický webserver", str(exc), parent=self)
            self.status_var.set(str(exc))
            return
        if not self.runtime.running and not port_open(DEFAULT_HTTP_HOST, port):
            self._start_server()
            self._sync_controls()
            if not self.runtime.running:
                return
            url = self.runtime.dashboard_url
        webbrowser.open(url)
        self.status_var.set(f"Otevírám {url}")

    def _on_close(self) -> None:
        self._save_preferences()
        if self.runtime.running:
            self.runtime.stop()
        if self.runtime.relay_running:
            self.runtime.stop_relay()
        self.destroy()

    def destroy(self) -> None:
        self.runtime.show_launcher(False)
        super().destroy()


def run_launcher() -> int:
    app = LauncherApp()
    app.mainloop()
    return 0


if __name__ == "__main__":
    raise SystemExit(run_launcher())
