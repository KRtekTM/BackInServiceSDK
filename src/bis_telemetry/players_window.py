"""A small window with the players of the room: who may be sent away, blocked and let in again."""

from __future__ import annotations

import tkinter as tk
from tkinter import ttk
from typing import Any

from .i18n import text as worded
from .roomrules import HOST
from .runtime import BridgeRuntime


class PlayersWindow(tk.Toplevel):
    def __init__(self, parent: tk.Misc, runtime: BridgeRuntime) -> None:
        super().__init__(parent)
        self.title(worded("players.title"))
        self.resizable(False, False)
        self.transient(parent.winfo_toplevel())
        self.runtime = runtime
        self._rights: dict[str, list[str]] = {}
        self.columnconfigure(0, weight=1)
        self.players = ttk.Treeview(self, columns=("name", "role"), show="headings", height=8, selectmode="browse")
        self.players.heading("name", text=worded("players.name"), anchor="w")
        self.players.heading("role", text=worded("players.who"), anchor="w")
        self.players.column("name", width=230)
        self.players.column("role", width=170)
        self.players.grid(row=0, column=0, sticky="ew", padx=10, pady=(10, 4))
        self.players.bind("<<TreeviewSelect>>", lambda _event: self._sync_buttons())
        buttons = ttk.Frame(self)
        buttons.grid(row=1, column=0, sticky="w", padx=10, pady=(0, 8))
        self.kick_btn = ttk.Button(buttons, text=worded("players.kick"), command=lambda: self._act("kick"))
        self.kick_btn.pack(side="left")
        self.block_btn = ttk.Button(buttons, text=worded("players.block"), command=lambda: self._act("block"))
        self.block_btn.pack(side="left", padx=(8, 0))
        self.blocked_group = ttk.LabelFrame(self, text=worded("players.blocked"))
        self.blocked = ttk.Treeview(self.blocked_group, columns=("name",), show="", height=4, selectmode="browse")
        self.blocked.column("name", width=380)
        self.blocked.pack(fill="x", padx=8, pady=(4, 4))
        self.blocked.bind("<<TreeviewSelect>>", lambda _event: self._sync_buttons())
        self.unblock_btn = ttk.Button(self.blocked_group, text=worded("players.unblock"), command=self._unblock)
        self.unblock_btn.pack(anchor="w", padx=8, pady=(0, 8))
        self._refresh()

    @staticmethod
    def _role(player: dict[str, Any]) -> str:
        roles = [worded("players.you") if player.get("self") else "", worded("players.founder") if player.get("host") else "",
                 worded("players.admin") if player.get("admin") else ""]
        return ", ".join(role for role in roles if role) or worded("players.player")

    @staticmethod
    def _show(tree: ttk.Treeview, rows: dict[str, tuple[str, ...]]) -> None:
        """Changes only what is different, so that the selection stays."""
        for item in tree.get_children():
            if item not in rows:
                tree.delete(item)
        for index, (item, values) in enumerate(rows.items()):
            if not tree.exists(item):
                tree.insert("", index, iid=item, values=values)
            else:
                if tuple(map(str, tree.item(item, "values"))) != values:
                    tree.item(item, values=values)
                tree.move(item, "", index)

    @staticmethod
    def distinct_names(items: list[tuple[str, str, int]]) -> dict[str, str]:
        """Equal nicknames get a number by who came first, so the right one is sent away.

        An item is an id, a name and the order of joining.
        """
        names: dict[str, str] = {}
        count: dict[str, int] = {}
        for item_id, name, _ in sorted(items, key=lambda item: (item[2], item[0])):
            key = " ".join(name.casefold().split())
            count[key] = count.get(key, 0) + 1
            names[item_id] = name if count[key] == 1 else f"{name} ({count[key]})"
        return names

    def _refresh(self) -> None:
        payload = self.runtime.mp_payload()
        players = [player for player in payload["players"] if player.get("player_id") and not player.get("demo")]
        names = self.distinct_names([(player["player_id"], str(player.get("name") or "—"), player.get("joined", 0)) for player in players])
        blocked = self.distinct_names([(item["id"], item["name"], index) for index, item in enumerate(payload["blocked"])])
        self._rights = {player["player_id"]: player.get("rights") or [] for player in players}
        self._show(self.players, {player["player_id"]: (names[player["player_id"]], self._role(player)) for player in players})
        self._show(self.blocked, {item["id"]: (blocked[item["id"]],) for item in payload["blocked"]})
        if payload["role"] == HOST:
            self.blocked_group.grid(row=2, column=0, sticky="ew", padx=10, pady=(0, 10))
        else:
            self.blocked_group.grid_remove()
        self._sync_buttons()
        self.after(1000, self._refresh)

    def _sync_buttons(self) -> None:
        chosen = self.players.selection()
        rights = self._rights.get(chosen[0], []) if chosen else []
        self.kick_btn.state(["!disabled" if "kick" in rights else "disabled"])
        self.block_btn.state(["!disabled" if "block" in rights else "disabled"])
        self.unblock_btn.state(["!disabled" if self.blocked.selection() else "disabled"])

    def _act(self, action: str) -> None:
        for player_id in self.players.selection():
            self.runtime.room_action(action, player_id)

    def _unblock(self) -> None:
        for block_id in self.blocked.selection():
            self.runtime.room_action("unblock", block_id)
