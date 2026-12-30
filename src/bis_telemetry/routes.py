"""Who may have a route in a track layout that only one train can use.

Every game has its own dispatcher, so two of them could let two trains onto the
same track of the depot or of the turnbacks. The room therefore lends the whole layout to one player
at a time, here and nowhere else: on the relay, or on the computer of the
administrator, whose own game asks like all the others. The games say what they
need as long as they need it (``claims``), see ``ghost_lease.lua``: ``85`` for a
driver who waits, ``85!`` with a route set, ``85#`` with a train inside. On the line the
route follows, ``83!2in1``: every game then closes the signals that lead into it.
"""

from __future__ import annotations

import re
from collections.abc import Collection, Iterable, Mapping

# The signals and the sections of the layouts, the same as in ghost_lease.lua. The
# games use them themselves; here they are for players with an older SDK and for
# the routes of whoever is gone.
SIGNALS = {"85": frozenset(str(number) for number in (*range(8501, 8507), 8520, 8521, *range(8551, 8556), 8571)),
           "80": frozenset(("1520", "8001", "8002", "8003", "8004", "8009")),
           # The signals there open by themselves too, so only what the games say counts.
           "81": frozenset(), "82": frozenset(), "83": frozenset(), "84": frozenset()}
SECTIONS = {"85": frozenset((*range(8501, 8507), 8520, 8571)), "80": frozenset((1520, 8009))}
WAITS, ROUTE, INSIDE = "", "!", "#"
HOLD = "~"  # told to the games while nobody gets a new route
WARNED = "^"  # ``^1498``: that signal shows a warning only because the SDK holds the next one at Stop
GONE_S = 10.0  # who left or lost the connection may come back
SILENT_S = 60.0  # the game of a connected player does not answer
SHUT_S = 0.5  # until every game shows the Stop the administrator's game shows already
TURN_S = 15.0  # how long somebody whose dispatcher cannot set the route holds up the others


def layout_of(signal: str) -> str | None:
    return next((layout for layout, signals in SIGNALS.items() if signal in signals), None)


CLAIM = re.compile(r"(\d\d)([!#]?)(\d(?:in|out)\d(?:_a)?)?")


def _said(value: object) -> list[re.Match[str]]:
    items = value[:8] if isinstance(value, list) else []
    return [found for item in items if isinstance(item, str) and (found := CLAIM.fullmatch(item)) and found[1] in SIGNALS]


def claims_of(value: object) -> dict[str, str]:
    """What a game says it needs: layout -> how far it is."""
    return {found[1]: found[2] for found in _said(value)}


def codes_of(value: object) -> dict[str, str]:
    """Which route it is about: layout -> the name of the route in the game."""
    return {found[1]: found[3] for found in _said(value) if found[3]}


def signals_of(value: object) -> dict[str, str]:
    """The signals of the line a game says its route has opened: signal -> layout."""
    items = value[:8] if isinstance(value, list) else []
    return {item[3:]: item[:2] for item in items if isinstance(item, str) and re.fullmatch(r"8[1-4]@\d{4}", item)}


def warned_of(value: object) -> set[str]:
    """The signals a game has set to a warning itself, see ``warn_before`` in ghost_lease.lua."""
    items = value[:40] if isinstance(value, list) else []
    return {item[1:] for item in items if isinstance(item, str) and re.fullmatch(r"\^\d{4}", item)}


class RouteDesk:
    def __init__(self) -> None:
        self.warned: set[str] = set()  # for the next administrator, whose game cannot tell them from its own
        self.owners: dict[str, str] = {}
        self._codes: dict[str, str] = {}
        self._needed: dict[str, float] = {}
        self._stage: dict[str, str] = {}
        self._since: dict[str, float] = {}  # the owner only waits since then
        self._waiting: dict[tuple[str, str], None] = {}  # in the order of asking
        self._closing: dict[str, float | None] = {}  # nobody gets these before their signals show Stop; since when they do
        self._expected: set[str] = set()  # who has not come over to a new administrator yet
        self._gathers = 0.0  # how long they are waited for
        self._hold = False  # somebody has just dropped out, see VanishDesk.unsure
        self._left: set[str] = set()  # what is closing only if nobody of them has the route

    def shown(self) -> dict[str, str]:
        """What the games are told: the owners, ``83?`` for somebody else who waits there, ``83=`` for the route,
        ``~`` that for a while nobody gets a new one."""
        others = {f"{layout}?": player for layout, player in reversed(self._waiting) if self.owners.get(layout, player) != player}
        return {**self.owners, **others, **{f"{layout}=": code for layout, code in self._codes.items() if layout in self.owners},
                **({HOLD: ""} if self._hold else {}), **{WARNED + key: "" for key in sorted(self.warned)}}

    def inherit(self, owners: Mapping[str, str], now: float, expected: Collection[str] = (), still_open: Collection[str] = ()) -> None:
        """A new administrator goes on with what the room knows. Signals ``still_open`` in a layout
        nobody has are left from the last one, whose game was in the menu already, unless
        somebody says that the route is theirs."""
        self.owners = {layout: player for layout, player in owners.items() if layout in SIGNALS}
        self._codes = {layout[:-1]: code for layout, code in owners.items() if layout.endswith("=")}
        self.warned = {key[1:] for key in owners if key.startswith(WARNED)}
        self._needed, self._since = dict.fromkeys(self.owners, now), dict.fromkeys(self.owners, now)
        # Until they say it themselves, their trains may stand inside.
        self._stage = dict.fromkeys(self.owners, INSIDE)
        self._expected, self._gathers = set(expected), now + GONE_S
        self._left = {layout for layout in still_open if layout not in self.owners}
        self._closing = dict.fromkeys(self._left)

    def take(self, layout: str, player: str, now: float) -> None:
        if layout not in self.owners:
            self.owners[layout], self._stage[layout] = player, ROUTE
            self._needed[layout] = self._since[layout] = now

    def closing(self) -> Collection[str]:
        """The layouts whose signals the room is to close before anybody else gets them."""
        return self._closing.keys() - self._left

    def update(self, claims: Iterable[tuple[str, dict[str, str] | None]], still_open: Collection[str], now: float, vanished: Collection[str] = (),
               codes: Mapping[str, Mapping[str, str]] | None = None, hold: bool = False, warned: Collection[str] | None = None) -> bool:
        """``claims`` of everybody connected, ``None`` when the game is silent; ``still_open`` are
        the layouts with a signal open, ``vanished`` whose train is not there any more;
        with ``hold`` only who has a route already gets the layout. Tells whether ``shown`` changed."""
        said = {player: {} if player in vanished else layouts for player, layouts in claims}
        before, shown = dict(self.owners), self.shown()
        self._hold = hold
        if warned is not None:
            self.warned = set(warned)
        self._expected = {player for player in self._expected if player not in said} if now < self._gathers else set()
        for player, layouts in said.items():
            for layout in layouts or ():
                self._waiting.setdefault((layout, player))
        self._waiting = {(layout, player): None for layout, player in self._waiting
                         if player in said and (said[player] is None or layout in said[player])}
        for layout, player in before.items():
            layouts = said.get(player)
            if layouts is not None and layout in layouts:
                self._needed[layout], self._stage[layout] = now, layouts[layout]
                if layouts[layout] != WAITS:
                    self._since[layout] = now
                others = any(key[0] == layout and key[1] != player and said[key[1]] is not None for key in self._waiting)
                if not others or now - self._since[layout] < TURN_S:
                    continue
                self._waiting[layout, player] = self._waiting.pop((layout, player))  # to the end
            elif layouts is None:
                # A train that stands inside with its game frozen is still in the way.
                if player in said and (self._stage[layout] == INSIDE or now - self._needed[layout] < SILENT_S):
                    continue
                if player not in said and player not in vanished and now - self._needed[layout] < GONE_S:
                    continue
            del self.owners[layout], self._needed[layout], self._stage[layout], self._since[layout]
            if layout in still_open:
                self._closing[layout] = None
        theirs = {layout for layout in self._left if any((layouts or {}).get(layout, WAITS) != WAITS for layouts in said.values())}
        shut = {layout: None if layout in still_open else now if since is None else since for layout, since in self._closing.items()}
        self._closing = {layout: since for layout, since in shut.items() if layout not in theirs and (since is None or now - since < SHUT_S)}
        if said and not self._expected:
            self._left.clear()
        # Who has a route already comes first: the last administrator lent it and could not tell.
        for layout, player in sorted(self._waiting, key=lambda key: (said[key[1]] or {}).get(key[0], WAITS) == WAITS):
            if (layout not in self.owners and layout not in self._closing and said[player] is not None
                    and (not (self._expected or hold) or said[player][layout] != WAITS)):
                self.owners[layout] = player
                self._needed[layout] = self._since[layout] = now
                self._stage[layout] = said[player][layout]
        for layout, player in self.owners.items():
            if code := ((codes or {}).get(player) or {}).get(layout):
                self._codes[layout] = code
            elif said.get(player) is not None or before.get(layout) != player:
                self._codes.pop(layout, None)
        return self.shown() != shown
