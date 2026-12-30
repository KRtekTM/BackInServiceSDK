from __future__ import annotations

from collections.abc import Callable
import os
import sys
import threading
import time
import tkinter as tk
import webbrowser
from types import SimpleNamespace
from pathlib import Path
from tkinter import messagebox, ttk

from . import (
    DEFAULT_HTTP_HOST,
    DEFAULT_HTTP_PORT,
    DEFAULT_MP_HOST,
    DEFAULT_MP_PORT,
    GAME_STEAM_BUILD,
    __version__,
    place,
    extra,
    upgrade,
)
from .firewall import FirewallState, allow_multiplayer, inspect_firewall, remove_multiplayer
from .i18n import language, text as worded
from .install import (
    UE4SS_VERSION,
    VC_REDIST_URL,
    inspect_install,
    install_ue4ss,
    launch_game,
    uninstall_ue4ss,
    update_installed_mods,
)
from .keepsafe import protect, reveal
from .live import find_shipping_pid
from .loadcheck import UNKNOWN, check_loaded
from .nickname import default_player_name, read_save_nickname
from .notices import DEFAULT_NOTICES, NOTICE_KINDS
from .players_window import PlayersWindow
from .preferences import EXPERT, SIMPLE, first_view, load_launcher_settings, save_launcher_settings
from .radio import GRAFFITI, LIGHTS
from .roomrules import MAX_PASSWORD, MAX_PLAYERS, clean_limit
from .runtime import BridgeRuntime, fetch_json, port_open
from .sdk_menu import DASHBOARD, FINISH, UPDATE, SdkMenu
from .single import Calls, call_running
from .tkkeys import fix_typing
from .updates import WEBSITE_URL, Release, find_newer_release, tell_game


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
        raise RuntimeError(worded("launcher.port_number")) from exc
    if not 1 <= port <= 65535:
        raise RuntimeError(worded("launcher.port_range"))
    return port


def parse_host(value: str) -> str:
    host = str(value).strip()
    if not host:
        raise RuntimeError(worded("launcher.relay_address_empty"))
    return host


def parse_limit(value: str) -> int | None:
    """The player limit of a room; an empty field means no limit."""
    text = str(value).strip()
    limit = clean_limit(text)
    if text and limit is None:
        raise RuntimeError(worded("launcher.limit_range", most=MAX_PLAYERS))
    return limit


# Without a window the SDK ends with the game, or when the game does not come.
GAME_ENDED_S, NO_GAME_S = 5.0, 180.0
GAME_STARTS_S = 60.0  # then the button offers the game again
UPDATE_ERRORS = ("download", "damaged", "disk", "write", "start", "back")
REFUSALS = ("name_taken", "password_needed", "wrong_password", "full", "kicked", "blocked")


class ViewSwitch(tk.Frame):
    """Both views next to each other, the one that is open is filled with color."""

    def __init__(self, parent: tk.Misc, variable: tk.StringVar, command: Callable[[], object]) -> None:
        super().__init__(parent, background="#8a8a8a", padx=1, pady=1)
        self._variable = variable
        self.buttons = {
            view: tk.Radiobutton(
                self, text=worded(label), variable=variable, value=view, command=command,
                indicatoron=False, relief="flat", offrelief="flat", overrelief="flat", borderwidth=0, padx=10, pady=1,
            )
            for view, label in ((SIMPLE, "launcher.simple"), (EXPERT, "launcher.expert"))
        }
        for button in self.buttons.values():
            button.pack(side="left")
        self.paint()

    def paint(self) -> None:
        dark = _windows_uses_dark_mode()
        self.configure(background="#4a4a4a" if dark else "#c4c4c4")
        other = ("#2b2b2b", "#ffffff", "#3d3d3d") if dark else ("#f5f5f5", "#1a1a1a", "#dcebf9")
        for view, button in self.buttons.items():
            current = view == self._variable.get()
            back, text, over = ("#0067c0", "#ffffff", "#0067c0") if current else other
            button.configure(background=back, selectcolor=back, foreground=text, activebackground=over, activeforeground=text)


class OneClick(ttk.Frame):
    """The simple view: one large button and one line that says what goes on or what to do."""

    FILL, OFF = ("#0067c0", "#ffffff", "#1975c5"), ("#cfcfcf", "#6b6b6b")
    TONES = {"good": ("#1d7a1d", "#8fd18f"), "warning": ("#9a5b00", "#ffb454"), "plain": ("", "")}

    def __init__(self, parent: tk.Misc, line: tk.StringVar, command: Callable[[], object]) -> None:
        super().__init__(parent)
        self._tone = "plain"
        self.button = tk.Button(
            self, command=command, font=("Segoe UI", 16, "bold"), relief="flat", overrelief="flat", borderwidth=0,
            width=24, pady=12, highlightthickness=2,
        )
        self.button.bind("<Return>", lambda _event: self.button.invoke())
        self.button.pack(pady=(34, 10))
        self.bar = tk.Frame(self, height=4, width=300)
        self.bar.pack()
        self.done = tk.Frame(self.bar, background="#4cc2ff")
        self.line = ttk.Label(self, textvariable=line, wraplength=560, justify="center", font=("Segoe UI", 11))
        self.line.pack(pady=(10, 34))

    def show(self, text: str, tone: str, *, enabled: bool, progress: float | None) -> None:
        self._tone = tone
        self.button.configure(text=text, state="normal" if enabled else "disabled")
        if progress is None:
            self.done.place_forget()
        else:
            self.done.place(relx=0, rely=0, relheight=1, relwidth=min(1.0, max(0.02, progress)))
        self.paint()

    def paint(self) -> None:
        dark = _windows_uses_dark_mode() is True
        back, front, over = self.FILL
        off, off_text = ("#3a3a3a", "#aaaaaa") if dark else self.OFF
        enabled = str(self.button.cget("state")) == "normal"
        around = "#202020" if dark else "#f0f0f0"
        self.button.configure(
            background=back if enabled else off, foreground=front, activebackground=over, activeforeground=front,
            disabledforeground=off_text, highlightbackground=around, highlightcolor="#ffffff" if dark else "#1a1a1a",
        )
        ground = ("#444444" if dark else "#d0d0d0") if self.done.winfo_manager() else around
        self.bar.configure(background=ground)
        self.line.configure(foreground=self.TONES[self._tone][dark])


class LauncherApp(tk.Tk):
    def __init__(self, *, background: bool = False, after_update: bool = False, calls: Calls | None = None) -> None:
        super().__init__()
        self._background = background  # the game has started it
        if background:
            self.withdraw()
        self.title(worded("dashboard.title"))
        self._icon_path = _application_icon_path()
        if self._icon_path is not None:
            try:
                self.iconbitmap(str(self._icon_path))
                self.iconbitmap(default=str(self._icon_path))
            except tk.TclError:
                pass
        self.resizable(True, False)
        self.runtime = BridgeRuntime()
        self.sdk_menu = self.runtime.sdk_menu = SdkMenu(__version__)
        self._after_update, self._calls = after_update, calls
        self._game_seen, self._quiet_since = False, time.monotonic()
        self._menu_after_id: str | None = None
        self.runtime.show_launcher(True)
        self.busy = False
        self._load_check = UNKNOWN
        self._newer_version: str | None = None
        self._install_opens_vc = False
        # The simple view: what its button does now, and what became of the last click.
        self._facts: SimpleNamespace | None = None
        self._action: str | None = None
        self._clicked = False  # the work that runs was started by that button
        self._play_after_install = self._play_after_update = False
        self._update_failures = 0
        self._update_scripts_after_game = False
        self._problem: str | None = None
        self._progress = 0.1
        self._starting_until = 0.0
        self._multiplayer_widget_states: dict[ttk.Widget, bool] = {}
        preferences = load_launcher_settings()
        self._preferences_save_after_id: str | None = None
        self.view_var = tk.StringVar(value=preferences.get("view") or first_view(preferences))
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
        self.room_name_var = tk.StringVar(value=preferences.get("room_name", ""))
        self.room_limit_var = tk.StringVar(value=preferences.get("room_limit", ""))
        self.room_password_var = tk.StringVar(value=reveal(preferences.get("room_password_sealed", "")))
        self.client_password_var = tk.StringVar(value=reveal(preferences.get("client_password_sealed", "")))
        self._players_window: PlayersWindow | None = None
        self.status_var = tk.StringVar(value=worded("launcher.loading"))
        self.game_var = tk.StringVar(value=worded("launcher.game.loading"))
        self.game_folder_var = tk.StringVar(value=worded("launcher.folder", folder="…"))
        self.ue4ss_var = tk.StringVar(value="UE4SS: …")
        self.version_var = tk.StringVar(value=self._version_text())
        self.simple_var = tk.StringVar(value=worded("launcher.loading"))
        self.mod_scripts_var = tk.StringVar(value=worded("launcher.scripts.checking"))
        self.nick_var = tk.StringVar(value=worded("launcher.nickname.loading"))
        self.server_var = tk.StringVar(value=worded("launcher.server.off"))
        self.relay_var = tk.StringVar(value=worded("launcher.relay.off"))
        self.client_var = tk.StringVar(value=worded("launcher.client.off"))
        self._refused_note = ""
        self._old_scripts_loaded = False
        self._language = language()
        self._build()
        fix_typing(self)
        for variable in self._preference_variables():
            variable.trace_add("write", self._schedule_preferences_save)
        self._sync_controls()
        self._show_view()
        if "view" not in preferences:
            self._schedule_preferences_save()  # a relay used later must not change it
        for variable in (self.mod_scripts_var, self.status_var, self.simple_var):
            variable.trace_add("write", lambda *_args: self.after_idle(self._fit_height))
        self.status_var.trace_add("write", lambda *_args: self._show_simple() if self.busy else None)
        self.protocol("WM_DELETE_WINDOW", self._on_close)
        self.after(200, self.refresh_status)
        self._menu_after_id = self.after(200, self._serve_menu)
        threading.Thread(target=self._check_new_version, daemon=True).start()
        if sys.platform == "win32":
            self.after(1000, self._refresh_button_icon_theme)

    def _show_view(self) -> None:
        """The simple view has one button for everything, the expert one all the rest."""
        expert = self.view_var.get() == EXPERT
        for group in (self.status_group, self.install_group, self.server_group, self.relay_group, self.client_group):
            group.grid() if expert else group.grid_remove()
        for button in (self.launch_btn, self.update_btn):
            button.pack_forget()
        if expert:
            self.one_click.grid_remove()
            self.launch_btn.pack(side="right", padx=(12, 0))
            self.footer_label.pack(side="left")
        else:
            self.one_click.grid()
            self.footer_label.pack_forget()
        self._offer_new_version()
        self._show_simple()
        self.update_idletasks()  # the switch has to know its width
        self.view_switch.paint()
        self.footer_label.configure(wraplength=980 - 2 * 14 - 12 - self.view_switch.winfo_reqwidth())
        self.update_idletasks()
        width, height = max(980 if expert else 620, self.winfo_reqwidth()), self.winfo_reqheight()
        self.minsize(width, height)
        self.geometry(f"{width}x{height}")

    def _follow_language(self) -> None:
        """The language can be changed in the menu of the game while this window is open."""
        if language() == self._language:
            return
        self._language = language()
        if self._players_window is not None and self._players_window.winfo_exists():
            self._players_window.destroy()
        self._multiplayer_widget_states.clear()
        self.title(worded("dashboard.title"))
        self._content.destroy()
        self._build()
        fix_typing(self)
        self.version_var.set(self._version_text())
        self._sync_controls()
        self._show_view()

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
        root = self._content = ttk.Frame(self)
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
        ttk.Label(titles, text=worded("dashboard.title"), font=("Segoe UI", 16, "bold")).pack(anchor="w")
        ttk.Label(titles, textvariable=self.version_var).pack(anchor="w")
        self.launch_btn = self._make_icon_button(
            header,
            worded("launcher.launch"),
            "play",
            self._launch_game,
        )
        # Shown by _offer_new_version, only when there is something to download.
        self.update_btn = self._make_icon_button(
            header,
            worded("launcher.update_sdk") if self.sdk_menu.updatable else worded("launcher.get_new"),
            "install",
            self._update_sdk,
        )

        self.one_click = OneClick(root, self.simple_var, self._one_click)
        self.one_click.grid(row=1, column=0, columnspan=2, sticky="ew", padx=14)

        status = self.status_group = ttk.LabelFrame(root, text=worded("launcher.status"))
        status.grid(row=1, column=0, columnspan=2, sticky="ew", padx=14, pady=6)
        status.columnconfigure(0, weight=1)
        status.columnconfigure(1, weight=1)
        self.status_labels = [
            ttk.Label(status, textvariable=variable)
            for variable in (self.game_var, self.ue4ss_var, self.nick_var, self.server_var, self.relay_var, self.client_var)
        ]
        for index, label in enumerate(self.status_labels):
            label.grid(row=index % 3, column=index // 3, sticky="w", padx=10, pady=2)

        install = self.install_group = ttk.LabelFrame(root, text=worded("launcher.install.group"))
        install.grid(row=2, column=0, sticky="nsew", padx=(14, 7), pady=6)
        install.columnconfigure(0, weight=1)
        self.install_labels = [ttk.Label(install, textvariable=variable, wraplength=440) for variable in (self.game_folder_var, self.mod_scripts_var)]
        self.install_labels[0].grid(
            row=0, column=0, sticky="w", padx=10, pady=(6, 2)
        )
        components = ttk.Frame(install)
        components.grid(row=1, column=0, sticky="w", padx=10, pady=2)
        ttk.Checkbutton(
            components, text=worded("launcher.install.telemetry"), variable=self.telemetry_var
        ).pack(side="left", padx=(0, 16))
        ttk.Checkbutton(components, text=worded("launcher.install.ghost"), variable=self.ghost_var).pack(side="left")
        self.install_labels[1].grid(
            row=3, column=0, sticky="new", padx=10, pady=(4, 2)
        )
        buttons = ttk.Frame(install)
        buttons.grid(row=4, column=0, sticky="ew", padx=10, pady=8)
        self.install_btn = self._make_icon_button(
            buttons,
            worded("launcher.install.install"),
            "install",
            self._install,
        )
        self.install_btn.pack(side="left")
        self.uninstall_btn = self._make_icon_button(
            buttons,
            worded("launcher.install.uninstall"),
            "uninstall",
            self._uninstall,
        )
        self.uninstall_btn.pack(side="left", padx=4)
        self.firewall_btn = self._make_icon_button(
            buttons,
            worded("launcher.firewall.allow"),
            "firewall",
            self._toggle_firewall,
        )
        self.firewall_btn.pack(side="left")

        server = self.server_group = ttk.LabelFrame(root, text=worded("launcher.server.group"))
        server.grid(row=3, column=0, sticky="nsew", padx=(14, 7), pady=6)
        server.columnconfigure(0, weight=1)
        server.rowconfigure(3, weight=1)
        ttk.Label(server, text=worded("launcher.server.about")).grid(
            row=0, column=0, sticky="w", padx=10, pady=(6, 2)
        )
        source_row = ttk.Frame(server)
        source_row.grid(row=1, column=0, sticky="ew", padx=10, pady=4)
        ttk.Label(source_row, text=worded("launcher.server.source")).pack(side="left")
        source = ttk.Combobox(
            source_row,
            textvariable=self.source_var,
            values=("auto", "live", "ue4ss", "mock"),
            state="readonly",
            width=10,
        )
        source.pack(side="left", padx=8)
        self.source_box = source
        ttk.Label(source_row, text=worded("launcher.port")).pack(side="left", padx=(8, 0))
        self.port_entry = ttk.Entry(source_row, textvariable=self.port_var, width=8)
        self.port_entry.pack(side="left", padx=8)
        ttk.Label(source_row, text="auto = UE4SS / live / mock").pack(side="left")
        server_btns = ttk.Frame(server)
        server_btns.grid(row=3, column=0, sticky="sew", padx=10, pady=8)
        self.server_btn = self._make_icon_button(
            server_btns,
            worded("launcher.server.start"),
            "play",
            self._toggle_server,
        )
        self.server_btn.pack(side="left")
        self.reload_btn = self._make_icon_button(
            server_btns,
            worded("launcher.server.reload"),
            "refresh",
            self._reload_server,
        )
        self.reload_btn.pack(side="left", padx=8)
        self.open_btn = self._make_icon_button(
            server_btns,
            worded("launcher.server.open"),
            "dashboard",
            self._open_browser,
        )
        self.open_btn.pack(side="left")

        self.relay_group = ttk.LabelFrame(root, text=worded("launcher.relay.title"))
        self.relay_group.grid(row=2, column=1, rowspan=2, sticky="nsew", padx=(7, 14), pady=6)
        self.relay_group.columnconfigure(0, weight=1)
        self.relay_group.rowconfigure(8, weight=1)
        relay_row = ttk.Frame(self.relay_group)
        relay_row.grid(row=1, column=0, sticky="ew", padx=10, pady=4)
        ttk.Label(relay_row, text=worded("launcher.relay.listens")).pack(side="left")
        self.relay_bind_entry = ttk.Entry(relay_row, textvariable=self.relay_bind_var, width=14)
        self.relay_bind_entry.pack(side="left", padx=8)
        ttk.Label(relay_row, text=worded("launcher.port")).pack(side="left")
        self.relay_port_entry = ttk.Entry(relay_row, textvariable=self.relay_port_var, width=8)
        self.relay_port_entry.pack(side="left", padx=8)
        ttk.Label(relay_row, text=worded("launcher.relay.everywhere")).pack(side="left")
        room_row = ttk.Frame(self.relay_group)
        room_row.grid(row=2, column=0, sticky="ew", padx=10, pady=4)
        ttk.Label(room_row, text=worded("launcher.relay.name")).pack(side="left")
        self.room_name_entry = ttk.Entry(room_row, textvariable=self.room_name_var, width=18)
        self.room_name_entry.pack(side="left", fill="x", expand=True, padx=8)
        ttk.Label(room_row, text=worded("launcher.password")).pack(side="left")
        self.room_password_entry = ttk.Entry(room_row, textvariable=self.room_password_var, width=11, show="•")
        self.room_password_entry.pack(side="left", padx=8)
        ttk.Label(room_row, text=worded("launcher.relay.limit")).pack(side="left")
        self.room_limit_box = ttk.Spinbox(room_row, textvariable=self.room_limit_var, from_=1, to=MAX_PLAYERS, width=4)
        self.room_limit_box.pack(side="left", padx=(8, 0))
        world_row = ttk.Frame(self.relay_group)
        world_row.grid(row=4, column=0, sticky="w", padx=10, pady=2)
        self.disable_ai_check = ttk.Checkbutton(
            world_row,
            text=worded("rule.disable_ai_trains"),
            variable=self.disable_ai_trains_var,
            command=self._offer_shared_passengers,
        )
        self.disable_ai_check.pack(side="left", padx=(0, 16))
        self.train_collisions_check = ttk.Checkbutton(
            world_row,
            text=worded("rule.train_collisions"),
            variable=self.train_collisions_var,
        )
        self.train_collisions_check.pack(side="left", padx=(0, 16))
        self.tunnel_lights_check = ttk.Checkbutton(
            world_row,
            text=worded("rule.tunnel_lights"),
            variable=self.tunnel_lights_var,
            command=self._apply_tunnel_lights,
        )
        self.tunnel_lights_check.pack(side="left")
        drive_row = ttk.Frame(self.relay_group)
        drive_row.grid(row=5, column=0, sticky="w", padx=10, pady=2)
        self.ars_limits_check = ttk.Checkbutton(
            drive_row,
            text=worded("rule.ars_limits"),
            variable=self.ars_limits_var,
            command=self._apply_ars_limits,
        )
        self.ars_limits_check.pack(side="left", padx=(0, 16))
        self.shared_passengers_check = ttk.Checkbutton(
            drive_row,
            text=worded("rule.shared_passengers"),
            variable=self.shared_passengers_var,
            command=self._apply_shared_passengers,
        )
        self.shared_passengers_check.pack(side="left", padx=(0, 16))
        self.buy_equipment_check = ttk.Checkbutton(
            drive_row,
            text=worded("rule.buy_equipment"),
            variable=self.buy_equipment_var,
            command=self._apply_buy_equipment,
        )
        self.buy_equipment_check.pack(side="left")
        radio_row = ttk.Frame(self.relay_group)
        radio_row.grid(row=6, column=0, sticky="w", padx=10, pady=2)
        self.radio_chat_check = ttk.Checkbutton(
            radio_row,
            text=worded("rule.radio_chat"),
            variable=self.radio_chat_var,
            command=self._apply_radio_chat,
        )
        self.radio_chat_check.pack(side="left", padx=(0, 16))
        self.radio_actions_check = ttk.Checkbutton(
            radio_row,
            text=worded("rule.radio_actions"),
            variable=self.radio_actions_var,
            command=self._apply_radio_actions,
        )
        self.radio_actions_check.pack(side="left", padx=(0, 16))
        self.demo_check = ttk.Checkbutton(
            radio_row,
            text=worded("launcher.relay.demo"),
            variable=self.demo_var,
        )
        self.demo_check.pack(side="left")
        notice_group = ttk.LabelFrame(self.relay_group, text=worded("launcher.relay.notices"))
        notice_group.grid(row=7, column=0, sticky="ew", padx=10, pady=(6, 0))
        last_row = (len(NOTICE_KINDS) - 1) // 2
        for index, kind in enumerate(NOTICE_KINDS):
            ttk.Checkbutton(notice_group, text=worded(f"notice_kind.{kind}"), variable=self.notice_vars[kind], command=self._apply_notices).grid(
                # Room below the last row, or its background covers the border.
                row=index // 2, column=index % 2, sticky="w", padx=8, pady=(0, 6 if index // 2 == last_row else 0)
            )
        relay_btns = ttk.Frame(self.relay_group)
        relay_btns.grid(row=8, column=0, sticky="sew", padx=10, pady=8)
        self.relay_btn = self._make_icon_button(
            relay_btns,
            worded("launcher.relay.start"),
            "network",
            self._toggle_relay,
        )
        self.relay_btn.pack(side="left")
        self.wash_btn = ttk.Button(relay_btns, text=worded("launcher.wash"), command=self._wash_graffiti, state="disabled")
        self.wash_btn.pack(side="left", padx=(8, 0))
        self.players_btn = ttk.Button(relay_btns, text=worded("launcher.players"), command=self._show_players, state="disabled")
        self.players_btn.pack(side="left", padx=(8, 0))

        self.client_group = ttk.LabelFrame(root, text=worded("launcher.client.title"))
        self.client_group.grid(row=4, column=0, columnspan=2, sticky="ew", padx=14, pady=6)
        self.client_group.columnconfigure(0, weight=1)
        ttk.Label(self.client_group, text=worded("launcher.client.about")).grid(
            row=0, column=0, sticky="w", padx=10, pady=(6, 2)
        )
        client_row = ttk.Frame(self.client_group)
        client_row.grid(row=1, column=0, sticky="ew", padx=10, pady=(4, 8))
        ttk.Label(client_row, text=worded("launcher.client.address")).pack(side="left")
        self.client_host_entry = ttk.Entry(client_row, textvariable=self.client_host_var, width=14)
        self.client_host_entry.pack(side="left", fill="x", expand=True, padx=8)
        ttk.Label(client_row, text=worded("launcher.port")).pack(side="left")
        self.client_port_entry = ttk.Entry(client_row, textvariable=self.client_port_var, width=8)
        self.client_port_entry.pack(side="left", padx=8)
        ttk.Label(client_row, text=worded("launcher.password")).pack(side="left", padx=(8, 0))
        self.client_password_entry = ttk.Entry(client_row, textvariable=self.client_password_var, width=11, show="•")
        self.client_password_entry.pack(side="left", padx=8)
        ttk.Label(client_row, text=worded("launcher.client.nickname")).pack(side="left", padx=(8, 0))
        self.name_entry = ttk.Entry(client_row, textvariable=self.name_var, width=18)
        self.name_entry.pack(side="left", fill="x", expand=True, padx=8)
        self.reload_name_btn = self._make_icon_button(
            client_row,
            worded("launcher.client.read_name"),
            "profile",
            self._reload_name,
        )
        self.reload_name_btn.pack(side="left")
        self.client_btn = self._make_icon_button(
            client_row,
            worded("launcher.client.connect"),
            "connect",
            self._toggle_client,
        )
        self.client_btn.pack(side="left", padx=(8, 0))

        footer = ttk.Frame(root)
        footer.grid(row=5, column=0, columnspan=2, sticky="ew", padx=14, pady=(2, 6))
        self.footer_label = ttk.Label(footer, textvariable=self.status_var)
        self.footer_label.pack(side="left")
        self.view_switch = ViewSwitch(footer, self.view_var, self._show_view)
        self.view_switch.pack(side="right", padx=(12, 0))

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
                self.view_switch.paint()
                self.one_click.paint()
        if sys.platform == "win32":
            self.after(1000, self._refresh_button_icon_theme)

    def set_busy(self, busy: bool, message: str | None = None) -> None:
        self.busy = busy
        self._sync_controls()
        if message:
            self.status_var.set(message)

    def _preference_variables(self) -> tuple[tk.Variable, ...]:
        return (
            self.view_var,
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
            self.room_name_var,
            self.room_limit_var,
            self.room_password_var,
            self.client_password_var,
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
                    "view": self.view_var.get(),
                    "source": self.source_var.get(),
                    "player_name": self.name_var.get(),
                    "http_port": self.port_var.get(),
                    "relay_bind_host": self.relay_bind_var.get(),
                    "relay_port": self.relay_port_var.get(),
                    "client_host": self.client_host_var.get(),
                    "client_port": self.client_port_var.get(),
                    "room_name": self.room_name_var.get(),
                    "room_limit": self.room_limit_var.get(),
                    "room_password_sealed": protect(self.room_password_var.get()),
                    "client_password_sealed": protect(self.client_password_var.get()),
                }
            )
        except OSError as exc:
            self.status_var.set(worded("launcher.not_saved", error=exc))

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
        stale = stale_telemetry or stale_ghost
        # New files do not help a game that has already loaded the old ones.
        self._old_scripts_loaded = game_running and (stale or self._old_scripts_loaded)
        tell_game(version=self._newer_version, scripts="old" if stale else "restart" if self._old_scripts_loaded else None)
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
            install_button_text = worded("launcher.install.install")
            install_button_icon = "install"
            install_action_available = telemetry_selected or ghost_selected
        elif stale_telemetry or stale_ghost:
            install_button_text = worded("launcher.install.update", parts=self._mod_names(stale_telemetry, stale_ghost))
            install_button_icon = "refresh"
            install_action_available = True
        elif not telemetry_selected and not ghost_selected:
            install_button_text = worded("launcher.install.pick")
            install_button_icon = "select"
            install_action_available = False
        elif missing_selected and removal_selected:
            install_button_text = worded("launcher.install.change")
            install_button_icon = "select"
            install_action_available = True
        elif missing_selected:
            install_button_text = worded("launcher.install.add", parts=self._mod_names(
                telemetry_selected and not telemetry_installed,
                ghost_selected and not ghost_installed,
            ))
            install_button_icon = "install"
            install_action_available = True
        elif removal_selected:
            install_button_text = worded("launcher.install.change")
            install_button_icon = "select"
            install_action_available = True
        elif getattr(status, "ue4ss_current", None) is False:
            install_button_text = worded("launcher.install.reinstall")
            install_button_icon = "refresh"
            install_action_available = True
        elif unknown_selected:
            install_button_text = worded("launcher.install.reinstall_scripts")
            install_button_icon = "refresh"
            install_action_available = True
        else:
            install_button_text = worded("launcher.install.current")
            install_button_icon = "check"
            install_action_available = False
        # Never in place of the installation: the check of the libraries may be
        # wrong and the player must not get stuck on it.
        nothing_else = installed and not (stale_telemetry or stale_ghost or missing_selected or removal_selected)
        self._install_opens_vc = missing_vc and (nothing_else or self._load_check.loaded is False)
        if self._install_opens_vc:
            install_button_text = worded("launcher.install.vc")
            install_button_icon = "install"
        if missing_vc and self._load_check.loaded is not False:
            self.mod_scripts_var.set(
                worded("launcher.install.vc_missing")
                if self._install_opens_vc
                else worded("launcher.install.vc_later", text=self.mod_scripts_var.get())
            )
        self.install_btn.configure(text=install_button_text)
        self._set_button_icon(self.install_btn, install_button_icon)
        self._set_multiplayer_groups_enabled(ghost_installed and not self.busy)
        self._lock_running_settings(multiplayer_enabled=ghost_installed and not self.busy)
        self._sync_firewall_button()
        neither = not telemetry_selected and not ghost_selected
        self._facts = SimpleNamespace(
            found=bool(status and status.game_found), running=game_running, ue4ss=installed, stale=stale, missing_vc=missing_vc,
            # What to have in the game. Nothing is taken away here, and with nothing chosen it is both.
            telemetry=telemetry_selected or telemetry_installed or neither, ghost=ghost_selected or ghost_installed or neither,
            telemetry_installed=telemetry_installed, ghost_installed=ghost_installed,
        )
        self._show_simple()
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
            text=worded("launcher.server.stop") if self.runtime.running else worded("launcher.server.start")
        )
        self._set_button_icon(self.server_btn, "stop" if self.runtime.running else "play")
        self.relay_btn.configure(
            text=worded("launcher.relay.stop") if self.runtime.relay_running else worded("launcher.relay.start")
        )
        self._set_button_icon(self.relay_btn, "stop" if self.runtime.relay_running else "network")
        self.wash_btn.configure(state="normal" if self.runtime.relay_running else "disabled")
        self.players_btn.configure(state="normal" if self.runtime.room_role() is not None else "disabled")
        self.client_btn.configure(text=worded("launcher.client.disconnect") if self.mp_var.get() else worded("launcher.client.connect"))
        self._set_button_icon(self.client_btn, "disconnect" if self.mp_var.get() else "connect")

    @staticmethod
    def _mod_names(telemetry: bool, ghost: bool) -> str:
        names = []
        if telemetry:
            names.append(worded("launcher.part.telemetry"))
        if ghost:
            names.append(worded("launcher.part.multiplayer"))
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
            self.mod_scripts_var.set(worded("launcher.scripts.no_game"))
            return
        if not getattr(status, "ue4ss_installed", False):
            self.mod_scripts_var.set(worded("launcher.scripts.no_ue4ss"))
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
            messages.append(worded("launcher.scripts.old", parts=stale))
            if not getattr(status, "game_running", False):
                messages.append(worded("launcher.scripts.only_these"))
        if missing:
            messages.append(worded("launcher.scripts.missing", parts=missing))
        if unknown:
            messages.append(worded("launcher.scripts.unknown", parts=unknown))
        if getattr(status, "ue4ss_current", None) is False:
            version = getattr(status, "ue4ss_version", None)
            messages.append(
                worded("launcher.scripts.which_ue4ss", version=version, needed=UE4SS_VERSION) if version
                else worded("launcher.scripts.other_ue4ss", needed=UE4SS_VERSION)
            )
        if not messages:
            messages.append(worded("launcher.scripts.current"))
        if getattr(status, "game_running", False):
            messages.append(worded("launcher.scripts.close_game"))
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
            self.room_name_entry,
            self.room_password_entry,
            self.room_limit_box,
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
            self.client_password_entry,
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
        self._follow_language()
        self._offer_new_version()
        try:
            install_status = inspect_install()
            running = find_shipping_pid() is not None
            self._load_check = check_loaded(install_status)
            if install_status.game_found:
                if self._load_check.loaded is False:
                    self.game_var.set(self._load_check.headline)
                elif self._load_check.loaded and self.runtime.offers_rooms:
                    self.game_var.set(worded("launcher.game.rooms"))
                elif self._load_check.loaded and not (self.runtime.running or self.runtime.relay_running):
                    self.game_var.set(worded("launcher.game.nothing_on"))
                elif self._load_check.loaded:
                    self.game_var.set(worded("launcher.game.loaded"))
                else:
                    self.game_var.set(worded("launcher.game.runs") if running else worded("launcher.game.found"))
                self.game_folder_var.set(worded("launcher.folder", folder=install_status.game_root))
            else:
                self.game_folder_var.set(worded("launcher.folder_missing"))
                self.game_var.set(worded("launcher.game.missing"))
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
            found = bool(live_name or save_name)
            if live_name:
                source = worded("launcher.nickname.telemetry")
            elif save_name:
                source = worded("launcher.nickname.save")
            else:
                source = worded("launcher.nickname.unknown")
            if self.runtime.session is not None and (self.mp_var.get() or self.runtime.in_steam_room):
                used = self.runtime.session.name
                if self.runtime.in_steam_room:
                    source, nickname = worded("launcher.nickname.steam"), used
                elif used != nickname:
                    source = worded("launcher.nickname.own_differs", name=nickname) if found else worded("launcher.nickname.own")
                    nickname = used
            self.nick_var.set(worded("launcher.nickname.line", name=nickname, source=source))
            if self.runtime.running:
                self.server_var.set(
                    worded("launcher.server.on", address=self.runtime.dashboard_url, source=self.runtime.source_name)
                )
            elif port_open(DEFAULT_HTTP_HOST, watch_port):
                self.server_var.set(worded("launcher.server.port_taken", port=watch_port))
            else:
                self.server_var.set(worded("launcher.server.off"))
            if self.runtime.relay_running and self.runtime.relay is not None:
                self.relay_var.set(
                    worded("launcher.relay.on", address=f"{self.runtime.relay.host}:{self.runtime.relay.port}")
                )
            else:
                self.relay_var.set(worded("launcher.relay.off"))
            refused = self.runtime.session.refused if self.runtime.session is not None else None
            if refused and self.mp_var.get():
                self._client_refused(refused, self.runtime.session.refused_reason)
            if self.runtime.in_steam_room:
                self.client_var.set(self._steam_room_text())
            elif self.runtime.session is not None:
                payload = self.runtime.session.mp_payload()
                if payload.get("relay_connected"):
                    self.client_var.set(
                        worded("launcher.client.on", address=self._relay_address())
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
                    client_status = worded("launcher.client.waiting")
                    if relay_error:
                        relay_error = relay_error.replace("\r", " ").replace("\n", " ")[:160]
                        client_status = f"{client_status} — {relay_error}"
                    self.client_var.set(client_status)
                elif self.demo_var.get():
                    self.client_var.set(worded("launcher.client.demo"))
                else:
                    self.client_var.set(worded("launcher.client.off"))
            else:
                self.client_var.set(
                    worded("launcher.client.off") + self._refused_note
                )
            self._sync_controls(install_status)
            self._show_requests()
            if not self.busy:
                self.status_var.set(self._update_text() or worded("launcher.ready"))
            if self._after_update:
                self._after_update = False
                upgrade.report_started()
            if not self.runtime.running and self.sdk_menu.state()["dashboard"]:
                self.sdk_menu.show_dashboard("")
            if self._follow_game(running):
                return
        except Exception as exc:  # noqa: BLE001
            self.status_var.set(str(exc))
        self.after(1000, self.refresh_status)

    def _steam_room_text(self) -> str:
        payload = self.runtime.mp_payload()
        room = payload.get("room") or {}
        count = len(payload["players"])
        name = room.get("name") or worded("launcher.steam_joining")
        if room.get("max_players"):
            return worded("launcher.steam_room_of", name=name, players=count, most=room["max_players"])
        return worded("launcher.steam_room", name=name, players=count)

    def _relay_address(self) -> str:
        return f"{self.client_host_var.get().strip()}:{self.client_port_var.get().strip()}"

    def _version_text(self) -> str:
        text = worded("launcher.version", build=GAME_STEAM_BUILD, version=__version__)
        return text if self._newer_version is None else text + worded("launcher.newer", version=self._newer_version)

    def _check_new_version(self) -> None:
        """Runs in its own thread, so it leaves the window to refresh_status."""
        self._found_release(find_newer_release())

    def _found_release(self, release: Release | None) -> None:
        if release is not None:
            self.sdk_menu.offer(release)
            self._newer_version = release.version

    def _offer_new_version(self) -> None:
        if self._newer_version is None or self.update_btn.winfo_manager():
            return
        self.version_var.set(self._version_text())
        if self.view_var.get() == EXPERT:
            self.update_btn.pack(side="right", padx=(12, 0))

    def _open_website(self) -> None:
        webbrowser.open(WEBSITE_URL)
        self.status_var.set(worded("launcher.opening", address=WEBSITE_URL))

    # The update of the SDK and the item "SDK" in the menu of the game

    def _update_sdk(self) -> None:
        if self.sdk_menu.state()["status"] == "website":
            self._open_website()
        else:
            self.sdk_menu.download()

    def _update_text(self) -> str | None:
        state = self.sdk_menu.state()
        if state["status"] in ("downloading", "ready"):
            return worded(f"launcher.progress.{state['status']}", version=state["new"], percent=state["percent"])
        if state["error"] in UPDATE_ERRORS:
            return worded(f"launcher.update.{state['error']}")
        return None

    def _serve_menu(self) -> None:
        for action in self.sdk_menu.asked():
            if action == DASHBOARD:
                self._serve_dashboard()
            elif action == UPDATE:
                self.sdk_menu.download()
            elif action == FINISH:
                self.sdk_menu.restart()
        if self._calls is not None and self._calls.called():
            self._show_window()
        self._menu_after_id = self.after(150, self._serve_menu)

    def _serve_dashboard(self) -> None:
        """For the game, which opens the browser itself and has no use for a message in a window."""
        try:
            if not self.runtime.running and not port_open(DEFAULT_HTTP_HOST, self._selected_port()):
                kwargs = self._server_kwargs()
                if self.runtime.in_steam_room:
                    kwargs.update(multiplayer=False, demo=False)
                self.runtime.start(**kwargs)
            url = self.runtime.dashboard_url if self.runtime.running else self._dashboard_url()
        except Exception as exc:  # noqa: BLE001
            self.status_var.set(str(exc))
            self.sdk_menu.show_dashboard("", failed=True)
            return
        self.sdk_menu.show_dashboard(url)

    def _show_window(self) -> None:
        self.deiconify()
        self.lift()
        self.attributes("-topmost", True)
        self.after(300, lambda: self.attributes("-topmost", False))
        self.focus_force()

    def _follow_game(self, running: bool) -> bool:
        """What waits for the end of the game. True when this launcher ends with it."""
        if running:
            self._game_seen, self._quiet_since = True, time.monotonic()
            self._starting_until, self._play_after_update = 0.0, False
            self._problem = None
            self._update_scripts_after_game = self._facts is not None and self._facts.stale
            return False
        if self.busy:
            self._quiet_since = time.monotonic()
            return False
        if self._update_scripts_after_game:
            self._update_scripts_after_game = False
            if self.view_var.get() == SIMPLE and self.state() != "withdrawn" and self._facts.stale:
                self._install_simply(play=False)
                return False
        if self._play_after_update and not self.sdk_menu.downloading:
            if self.sdk_menu.ready is not None:
                self.sdk_menu.restart()
            else:
                self._update_failed()
        if self.sdk_menu.ready is not None and not self.runtime.relay_running and self.runtime.session is None:
            self._switch_sdk()
            return False
        if not self._background or self.state() != "withdrawn" or self.sdk_menu.downloading:
            return False
        if time.monotonic() - self._quiet_since < (GAME_ENDED_S if self._game_seen else NO_GAME_S):
            return False
        if self.runtime.relay_running:
            self._show_window()  # others may play there, so the player decides
            return False
        self._end()
        return True

    def _switch_sdk(self) -> None:
        """Hands over to the downloaded version, see upgrade.py."""
        self._save_preferences()
        start_game = self.sdk_menu.restarting
        arguments = [place.BACKGROUND] if self.state() == "withdrawn" else []
        self.set_busy(True, worded("launcher.updating"))
        if self.runtime.running:
            self.runtime.stop()
        self.runtime.show_launcher(False)

        def worker() -> None:
            try:
                upgrade.switch(arguments)
            except Exception as exc:  # noqa: BLE001
                code = exc.code if isinstance(exc, upgrade.UpgradeError) else "write"
                self.after(0, lambda: self._switched(start_game, code))
                return
            self.after(0, lambda: self._switched(start_game, None))

        threading.Thread(target=worker, daemon=True).start()

    def _switched(self, start_game: bool, problem: str | None) -> None:
        if problem is not None:
            self.runtime.show_launcher(True)
            self.sdk_menu.failed(problem)
            self._quiet_since, self._game_seen = time.monotonic(), False
            self.set_busy(False)
            self.status_var.set(worded(f"launcher.update.{problem if problem in UPDATE_ERRORS else 'write'}"))
            if self._play_after_update:
                self._update_failed()
                return
        if start_game:
            try:
                launch_game()
            except Exception as exc:  # noqa: BLE001
                self.status_var.set(str(exc))
        if problem is None:
            self.destroy()

    def _tell_step(self, step: str) -> None:
        """What the installation is just doing; it runs outside the window."""
        text = worded({"save": "launcher.step.save", "download": "launcher.step.download"}.get(step, "launcher.step.game"))

        def show() -> None:
            self._progress = {"save": 0.15, "download": 0.45}.get(step, 0.8)
            self.status_var.set(text)

        self.after(0, show)

    def _placed(self, work: Callable[[], object]) -> Callable[[], object]:
        """The installation into the game, together with the lasting place of the SDK."""
        def both() -> object:
            if place.is_release():
                self._tell_step("save")
                place.install_self()
            elif place.is_home():
                place.register()
            self._tell_step("game")
            return work()

        return both

    # The simple view

    def _simple_look(self) -> tuple[str | None, str, str, str, float | None]:
        """What the button does, what is written on it and under it, the color of that, and how far the work is."""
        facts, menu = self._facts, self.sdk_menu.state()
        if self.busy:
            return None, worded("launcher.working"), self.status_var.get(), "plain", self._progress
        if facts.running:
            if not facts.ue4ss or facts.telemetry > facts.telemetry_installed or facts.ghost > facts.ghost_installed:
                line, tone = worded("install.close_game"), "warning"
            elif facts.stale:
                line, tone = worded("launcher.one.close"), "warning"
            elif self._old_scripts_loaded:
                line, tone = worded("launcher.one.restart"), "warning"
            elif self._load_check.loaded is False:
                line, tone = self._load_check.reason, "warning"
            elif menu["status"] in ("downloading", "ready"):
                line, tone = self._update_text(), "plain"
            else:
                line, tone = worded("launcher.one.multiplayer"), "good"
            return None, worded("launcher.one.runs"), line, tone, None
        idle = not self.runtime.relay_running and self.runtime.session is None  # others may play here
        if menu["status"] == "downloading" or menu["status"] == "ready" and idle:
            return None, worded("launcher.working"), self._update_text(), "plain", menu["percent"] / 100
        if time.monotonic() < self._starting_until:
            return None, worded("launcher.working"), worded("launcher.one.starting"), "plain", 1.0
        if self._problem is not None:
            return "retry", worded("launcher.one.retry"), self._problem, "warning", None
        if not facts.found:
            return "retry", worded("launcher.one.retry"), worded("launcher.one.no_game"), "warning", None
        if not facts.ue4ss:
            return "install", worded("launcher.one.install"), worded("launcher.one.install_line"), "plain", None
        if facts.telemetry > facts.telemetry_installed or facts.ghost > facts.ghost_installed:
            return "install", worded("launcher.one.install"), worded("launcher.one.scripts_line"), "plain", None
        # An update that has failed twice, or did not start the last time, does not stand in the way of the game.
        offered = menu["status"] == "offer" and idle
        if offered and not (self._update_failures > 1 or not self._update_failures and upgrade.failed_version() == self._newer_version):
            return "update", worded("launcher.one.update"), worded("launcher.one.update_line"), "plain", None
        if facts.stale:
            return "install", worded("launcher.one.update"), worded("launcher.one.scripts_line"), "plain", None
        if facts.missing_vc:
            return "vc", worded("launcher.install.vc"), worded("launcher.one.vc_line"), "warning", None
        if offered and menu["error"] in UPDATE_ERRORS:
            return "play", worded("launcher.one.play"), self._update_text(), "warning", None
        return "play", worded("launcher.one.play"), worded("launcher.one.ready"), "good", None

    def _show_simple(self) -> None:
        if self._facts is None:
            return
        self._action, text, line, tone, progress = self._simple_look()
        self.one_click.show(text, tone, enabled=self._action is not None, progress=progress)
        if self.simple_var.get() != line:
            self.simple_var.set(line)

    def _one_click(self) -> None:
        """Does all that is needed for playing, up to the running game."""
        if self._action == "retry":
            self._problem = None
            self._sync_controls()
        if self._action == "install":
            self._install_simply(play=True)
        elif self._action == "update":
            self._play_after_update = True
            self.sdk_menu.download()
        elif self._action == "vc":
            webbrowser.open(VC_REDIST_URL)
        elif self._action == "play":
            self._play()
        self._show_simple()

    def _install_simply(self, *, play: bool) -> None:
        facts = self._facts
        complete = facts.ue4ss and facts.telemetry == facts.telemetry_installed and facts.ghost == facts.ghost_installed
        if complete and not play:
            status = inspect_install()
            old = {"telemetry": status.telemetry_mod_outdated is True, "ghost": status.ghost_mod_outdated is True}
            if not any(old.values()):
                return
            work = lambda: update_installed_mods(**old)  # noqa: E731
        else:
            work = lambda: install_ue4ss(telemetry=facts.telemetry, ghost=facts.ghost, tell=self._tell_step)  # noqa: E731
        self._clicked, self._play_after_install, self._progress = True, play, 0.1
        self._run_bg(self._placed(work), worded("launcher.installed"))

    def _play(self) -> None:
        try:
            launch_game()
        except Exception as exc:  # noqa: BLE001
            self._problem = self._reason(exc)
        else:
            self._starting_until = time.monotonic() + GAME_STARTS_S
        self._show_simple()

    def _update_failed(self) -> None:
        self._play_after_update = False
        self._update_failures += 1
        if self._update_failures < 2:
            self._problem = self._update_text() or worded("launcher.update.write")
        self._show_simple()

    @staticmethod
    def _reason(exc: Exception) -> str:
        """Our own errors are written for the player, those of the system are not."""
        return str(exc) if type(exc) in (RuntimeError, FileNotFoundError) and str(exc) and not getattr(exc, "errno", None) else worded("launcher.one.write")

    def _reload_name(self) -> None:
        nickname = None
        if self.runtime.running and self.runtime.store:
            nickname = self.runtime.store.latest().player_name
        nickname = nickname or read_save_nickname()
        if nickname:
            self.name_var.set(nickname)
            self.status_var.set(worded("launcher.nickname.loaded", name=nickname))
        else:
            self.status_var.set(worded("launcher.nickname.nowhere"))

    def _run_bg(self, work, done_message: str) -> None:
        if self.busy:
            return
        self.set_busy(True, worded("launcher.working"))

        def worker() -> None:
            try:
                result = work()
            except Exception as exc:  # noqa: BLE001
                problem = exc  # Python forgets ``exc`` before the window gets to it
                self.after(0, lambda: self._bg_fail(problem))
                return
            self.after(0, lambda: self._bg_done(done_message, result))

        threading.Thread(target=worker, daemon=True).start()

    def _bg_done(self, message: str, result) -> None:
        clicked, self._clicked = self._clicked, False
        self.set_busy(False)
        if clicked and self._play_after_install and not self._facts.missing_vc:
            self._play()
        extra = ""
        if hasattr(result, "summary"):
            extra = " " + result.summary()
        self.status_var.set(message + extra)
        if place.is_release() and place.hand_over([upgrade.AFTER_UPDATE]):
            self._end()  # goes on from the lasting folder

    def _bg_fail(self, exc: Exception) -> None:
        clicked, self._clicked = self._clicked, False
        if clicked:
            self._problem = self._reason(exc)
        self.set_busy(False)
        self.status_var.set(str(exc))
        if clicked:
            return
        messagebox.showerror(worded("dashboard.title"), str(exc), parent=self)

    def _install(self) -> None:
        if self._install_opens_vc:
            webbrowser.open(VC_REDIST_URL)
            self.status_var.set(worded("launcher.opening", address=VC_REDIST_URL))
            return
        status = inspect_install()
        stale_telemetry = bool(
            status.telemetry_mod and status.telemetry_mod_outdated is True
        )
        stale_ghost = bool(status.ghost_mod and status.ghost_mod_outdated is True)
        if status.ue4ss_installed and (stale_telemetry or stale_ghost):
            self._run_bg(
                self._placed(lambda: update_installed_mods(telemetry=stale_telemetry, ghost=stale_ghost)),
                worded("launcher.scripts.updated"),
            )
            return
        telemetry = self.telemetry_var.get()
        ghost = self.ghost_var.get()
        scripts_match = status.telemetry_mod == telemetry and status.ghost_mod == ghost
        if status.ue4ss_installed and status.ue4ss_current is False and scripts_match:
            if messagebox.askokcancel(
                worded("launcher.install.reinstall"),
                worded("launcher.reinstall_ask", version=UE4SS_VERSION),
                parent=self,
            ):
                self._run_bg(
                    self._placed(lambda: install_ue4ss(telemetry=telemetry, ghost=ghost, replace_ue4ss=True, tell=self._tell_step)),
                    worded("launcher.reinstalled"),
                )
            return
        self._run_bg(
            self._placed(lambda: install_ue4ss(telemetry=telemetry, ghost=ghost, tell=self._tell_step)),
            worded("launcher.installed"),
        )

    def _uninstall(self) -> None:
        if not messagebox.askyesno(worded("launcher.install.uninstall"), worded("launcher.uninstall_ask"), parent=self):
            return
        def work() -> object:
            if place.is_home():
                place.unregister()
            return uninstall_ue4ss()

        self._run_bg(work, worded("launcher.uninstalled"))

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
        key, icon = {
            "missing": ("launcher.firewall.allow", "firewall"),
            "outdated": ("launcher.firewall.change", "refresh"),
            "ready": ("launcher.firewall.remove", "uninstall"),
        }[rules]
        self.firewall_btn.configure(text=worded(key))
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
                worded("launcher.firewall.remove_ask"),
                parent=self,
            ):
                self._run_bg(lambda: remove_multiplayer(window=window), worded("launcher.done"))
            return
        if not messagebox.askokcancel(
            "Windows Firewall",
            worded("launcher.firewall.allow_ask", relay=relay_port, client=client_port),
            parent=self,
        ):
            return
        unblock: tuple[str, ...] = ()
        if state.blocking:
            answer = messagebox.askyesnocancel(
                "Windows Firewall",
                worded("launcher.firewall.unblock_ask"),
                parent=self,
            )
            if answer is None:
                return
            if answer:
                unblock = state.blocking
        self._run_bg(
            lambda: allow_multiplayer(relay_port, client_port, unblock=unblock, window=window),
            worded("launcher.done"),
        )

    def _launch_game(self) -> None:
        if find_shipping_pid() is not None:
            self.launch_btn.configure(state="disabled")
            self.status_var.set(worded("launcher.game.already"))
            return
        try:
            target = launch_game()
        except Exception as exc:  # noqa: BLE001
            messagebox.showerror(worded("launcher.game.title"), str(exc), parent=self)
            self.status_var.set(str(exc))
            return
        self.status_var.set(worded("launcher.game.starting", program=target))

    def _server_kwargs(self) -> dict:
        return {
            "source": self.source_var.get(),
            "port": self._selected_port(),
            "multiplayer": self.mp_var.get(),
            "demo": self.demo_var.get(),
            "name": self.name_var.get(),
            "start_relay": False,
            "relay_host": parse_host(self.client_host_var.get()),
            "relay_port": parse_http_port(self.client_port_var.get()),
            "relay_password": self.client_password_var.get()[:MAX_PASSWORD],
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
            return worded("launcher.asked", label=label, name=name if len(name) <= room else name[:room - 1] + "…") if name else label

        self.tunnel_lights_check.configure(text=text(worded("rule.tunnel_lights"), LIGHTS, 9))
        self.wash_btn.configure(text=text(worded("launcher.wash_short"), GRAFFITI, 16) if GRAFFITI in asked else worded("launcher.wash"))

    def _show_players(self) -> None:
        if self._players_window is not None and self._players_window.winfo_exists():
            self._players_window.lift()
            return
        self._players_window = PlayersWindow(self, self.runtime)

    def _wash_graffiti(self) -> None:
        if self.runtime.relay_running and self.runtime.relay is not None:
            count = self.runtime.relay.wash_graffiti()
            self.status_var.set(worded("launcher.washed", number=count) if count else worded("launcher.nothing_to_wash"))

    def _start_relay(self) -> None:
        try:
            host = parse_host(self.relay_bind_var.get())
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
                room_name=self.room_name_var.get(),
                room_password=self.room_password_var.get()[:MAX_PASSWORD],
                max_players=parse_limit(self.room_limit_var.get()),
            )
        except Exception as exc:  # noqa: BLE001
            messagebox.showerror(worded("launcher.relay.title"), str(exc), parent=self)
            self.status_var.set(str(exc))
            return
        self.status_var.set(worded("launcher.relay.runs", address=f"{host}:{port}"))

    def _stop_relay(self) -> None:
        if not self.runtime.relay_running:
            self.status_var.set(worded("launcher.relay.not_here"))
            return
        self.runtime.stop_relay()
        self.status_var.set(worded("launcher.relay.stopped"))

    def _toggle_client(self) -> None:
        if self.mp_var.get():
            self._disconnect_client()
        else:
            self._connect_client()
        self._sync_controls()

    def _client_refused(self, reason: str, code: str | None = None) -> None:
        """Opens the fields for a correction, the webserver goes on alone."""
        self._disconnect_client()
        self._refused_note = worded(f"launcher.refused.{code if code in REFUSALS else 'other'}")
        # Not from here: the window would wait for the answer.
        self.after(0, lambda: messagebox.showerror(worded("launcher.client.title"), reason, parent=self))

    def _connect_client(self) -> None:
        self._refused_note = ""
        self.mp_var.set(True)
        started = self._reload_server() if self.runtime.running else self._start_server()
        if not started:
            self.mp_var.set(False)  # leaves the address open for a correction
            return
        self.status_var.set(
            worded("launcher.client.connecting", address=self._relay_address())
        )

    def _disconnect_client(self) -> None:
        if not self.mp_var.get():
            self.status_var.set(worded("launcher.client.not_here"))
            return
        self.mp_var.set(False)
        if self.runtime.running:
            self._reload_server()
            if self.runtime.running:
                self.status_var.set(worded("launcher.client.disconnected"))
            return
        self.status_var.set(worded("launcher.client.disconnected"))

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
            messagebox.showerror(worded("launcher.server.title"), str(exc), parent=self)
            self.status_var.set(str(exc))
            return False
        self.status_var.set(worded("launcher.server.started", address=self.runtime.dashboard_url, source=kind))
        return True

    def _reload_server(self) -> bool:
        try:
            kwargs = self._server_kwargs()
        except Exception as exc:  # noqa: BLE001
            messagebox.showerror(worded("launcher.server.title"), str(exc), parent=self)
            self.status_var.set(str(exc))
            return False
        if self.runtime.in_steam_room and (kwargs["multiplayer"] or kwargs["demo"]):
            messagebox.showerror("Multiplayer", worded("runtime.in_room"), parent=self)
            self.status_var.set(worded("runtime.in_room"))
            return False  # the webserver goes on
        if self.runtime.running:
            self.runtime.stop()
            time.sleep(0.15)
        last_error: Exception | None = None
        for _attempt in range(8):
            try:
                kind = self.runtime.start(**kwargs)
                self.status_var.set(
                    worded("launcher.server.reloaded", address=self.runtime.dashboard_url, source=kind)
                )
                return True
            except Exception as exc:  # noqa: BLE001
                last_error = exc
                time.sleep(0.1)
        messagebox.showerror(worded("launcher.server.title"), str(last_error), parent=self)
        self.status_var.set(str(last_error))
        self.mp_var.set(False)  # the client ran inside the webserver
        return False

    def _stop_server(self) -> None:
        if not self.runtime.running:
            self.status_var.set(worded("launcher.server.not_here"))
            return
        self.runtime.stop()
        self.mp_var.set(False)
        self.status_var.set(worded("launcher.server.stopped"))

    def _open_browser(self) -> None:
        url = self._dashboard_url()
        try:
            port = self.runtime.port if self.runtime.running else self._selected_port()
        except RuntimeError as exc:
            messagebox.showerror(worded("launcher.server.title"), str(exc), parent=self)
            self.status_var.set(str(exc))
            return
        if not self.runtime.running and not port_open(DEFAULT_HTTP_HOST, port):
            self._start_server()
            self._sync_controls()
            if not self.runtime.running:
                return
            url = self.runtime.dashboard_url
        webbrowser.open(url)
        self.status_var.set(worded("launcher.opening", address=url))

    def _on_close(self) -> None:
        if self._background and find_shipping_pid() is not None:
            self.withdraw()  # its menu needs the SDK
            return
        self._end()

    def _end(self) -> None:
        self._save_preferences()
        if self.runtime.running:
            self.runtime.stop()
        if self.runtime.relay_running:
            self.runtime.stop_relay()
        self.destroy()

    def destroy(self) -> None:
        if self._menu_after_id is not None:
            self.after_cancel(self._menu_after_id)
            self._menu_after_id = None
        self.runtime.show_launcher(False)
        self.sdk_menu.close()
        super().destroy()


def _open_installed(arguments: list[str]) -> bool:
    """An unpacked release only installs: what is installed already goes on from its own folder."""
    try:
        if place.is_release() and place.read_current().get("version") is not None:
            if not place.hand_over(arguments):
                place.install_self()
                return place.hand_over(arguments)
            return True
    except Exception as exc:  # noqa: BLE001
        print(f"Installed SDK was not used: {exc}", file=sys.stderr)
    return False


def run_launcher(arguments: list[str] | None = None) -> int:
    arguments = list(arguments or [])
    background, after_update = place.BACKGROUND in arguments, upgrade.AFTER_UPDATE in arguments
    if _open_installed(arguments) or not after_update and call_running(show=not background):
        return 0
    try:
        place.adopt_store_settings()
    except OSError:
        pass  # the player fills them in again
    calls = Calls()
    try:
        app = LauncherApp(background=background, after_update=after_update, calls=calls)
        if place.is_home():
            threading.Thread(target=lambda: (place.rename_shortcut(), place.clean_up(), extra.clean_up()), daemon=True).start()
        app.mainloop()
    finally:
        calls.close()
    return 0


if __name__ == "__main__":
    raise SystemExit(run_launcher())
