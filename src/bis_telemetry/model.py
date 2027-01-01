from __future__ import annotations

from dataclasses import asdict, dataclass, field, fields
from typing import Any

from .i18n import known


SPEED_CM_S_TO_KM_H = 0.036


def _as_bool(value: Any) -> bool | None:
    if value is None:
        return None
    if isinstance(value, bool):
        return value
    if isinstance(value, (int, float)):
        return bool(value)
    if isinstance(value, str):
        lowered = value.strip().lower()
        if lowered in {"1", "true", "yes", "on"}:
            return True
        if lowered in {"0", "false", "no", "off", ""}:
            return False
    return None


def _as_float(value: Any) -> float | None:
    if value is None or value == "":
        return None
    try:
        return float(value)
    except (TypeError, ValueError):
        return None


def _as_int(value: Any) -> int | None:
    number = _as_float(value)
    if number is None:
        return None
    return int(number)


def _as_str(value: Any) -> str | None:
    if value is None:
        return None
    text = str(value).strip()
    return text or None


def cm_s_to_km_h(value: float | None) -> float | None:
    if value is None:
        return None
    return value * SPEED_CM_S_TO_KM_H


@dataclass
class Vec3:
    x: float | None = None
    y: float | None = None
    z: float | None = None

    @classmethod
    def from_dict(cls, payload: Any) -> "Vec3":
        if not isinstance(payload, dict):
            return cls()
        return cls(
            x=_as_float(payload.get("x")),
            y=_as_float(payload.get("y")),
            z=_as_float(payload.get("z")),
        )


@dataclass
class TrainTelemetry:
    name: str | None = None
    class_name: str | None = None
    consist_id: str | None = None
    evc: str | None = None  # the game's own mark of the train, not what is painted on it
    vehicle_number: str | None = None  # painted on the front of this car
    destination: str | None = None
    speed: float | None = None
    speedometer: float | None = None
    current_speed: float | None = None
    absolute_speed: float | None = None
    speed_limit: float | None = None
    # Blinking on the ARS panel for the next section; None when nothing blinks.
    next_speed_limit: float | None = None
    max_speed: float | None = None
    speed_cm_s: float | None = None
    speedometer_needle: float | None = None
    reverse: bool | None = None
    braking: bool | None = None
    parking_brake: bool | None = None
    door_open: bool | None = None
    left_door_open: bool | None = None
    right_door_open: bool | None = None
    station_id: str | None = None
    last_station: str | None = None
    terminal_1: str | None = None
    terminal_2: str | None = None
    direction_smer1: bool | None = None
    wagon_count: int | None = None
    service_ride: bool | None = None
    traction_voltage: float | None = None
    cabin_voltage: float | None = None
    main_pipe: float | None = None
    brake_pressure: float | None = None
    pneumatic_brake: float | None = None
    parking_brake_value: float | None = None
    camshaft_step: int | None = None
    camshaft_value: float | None = None
    thrust_state: int | None = None
    power: float | None = None
    ars_speed_ok: bool | None = None
    ars_warning: bool | None = None
    possessed: bool | None = None
    cabin_on: bool | None = None
    reverse_lever: bool | None = None
    route_code: str | None = None
    station_type: int | None = None
    sequence_number: str | None = None
    passengers: int | None = None
    headlights_on: bool | None = None
    headlight_state: int | None = None
    ars_neutral: bool | None = None
    ars_fail: bool | None = None
    ars_reset: bool | None = None
    ars_override: bool | None = None
    is_terminal: bool | None = None
    camshaft_target_step: int | None = None
    desired_speed: float | None = None
    positive_speed: float | None = None
    distance_detect_front: float | None = None
    distance_detect_back: float | None = None
    cabin_clock: str | None = None
    position: Vec3 = field(default_factory=Vec3)
    rotation: Vec3 = field(default_factory=Vec3)
    world_position: Vec3 = field(default_factory=Vec3)
    map_lon: float | None = None
    map_lat: float | None = None
    spline_name: str | None = None
    spline_class: str | None = None
    spline_back_name: str | None = None
    spline_length_front: float | None = None
    spline_length_back: float | None = None
    wheel_distance_front: float | None = None
    wheel_distance_back: float | None = None
    render_position: Vec3 = field(default_factory=Vec3)
    render_rotation: Vec3 = field(default_factory=Vec3)
    # What it sounds like outside: volume of the motors, braking, turning, horn (1 or 0),
    # hiss of the air (its pitch, or 0).
    sound: list[float] | None = None
    # What was announced in it last: name of the recording in the game and when it began.
    announcement: list[Any] | None = None

    @classmethod
    def from_dict(cls, payload: dict[str, Any] | None) -> "TrainTelemetry":
        raw = payload or {}
        train = cls()
        bool_fields = {
            "reverse",
            "braking",
            "parking_brake",
            "door_open",
            "left_door_open",
            "right_door_open",
            "direction_smer1",
            "service_ride",
            "ars_speed_ok",
            "ars_warning",
            "possessed",
            "cabin_on",
            "reverse_lever",
            "headlights_on",
            "ars_neutral",
            "ars_fail",
            "ars_reset",
            "ars_override",
            "is_terminal",
        }
        int_fields = {
            "wagon_count",
            "camshaft_step",
            "thrust_state",
            "station_type",
            "passengers",
            "headlight_state",
            "camshaft_target_step",
        }
        str_fields = {
            "name",
            "class_name",
            "consist_id",
            "evc",
            "vehicle_number",
            "destination",
            "station_id",
            "last_station",
            "terminal_1",
            "terminal_2",
            "route_code",
            "sequence_number",
            "cabin_clock",
            "spline_name",
            "spline_class",
            "spline_back_name",
        }
        for item in fields(cls):
            if item.name in {"position", "rotation", "world_position", "render_position", "render_rotation"}:
                setattr(train, item.name, Vec3.from_dict(raw.get(item.name)))
            elif item.name == "sound":
                train.sound = _numbers(raw.get("sound"), 6)
            elif item.name == "announcement":
                train.announcement = announcement(raw.get("announcement"))
            elif item.name in bool_fields:
                setattr(train, item.name, _as_bool(raw.get(item.name)))
            elif item.name in int_fields:
                setattr(train, item.name, _as_int(raw.get(item.name)))
            elif item.name in str_fields:
                setattr(train, item.name, _as_str(raw.get(item.name)))
            else:
                setattr(train, item.name, _as_float(raw.get(item.name)))
        if not train.consist_id:
            train.consist_id = train.evc or train.name
        return train


# Doors a person opens by hand, from the driver's side door to the one between cars.
SWING_DOORS = ("driver", "front", "back", "back_2", "cab")


def _open_doors(value: Any) -> list[str] | None:
    return [door for door in SWING_DOORS if door in value] if isinstance(value, (list, tuple)) else None


@dataclass
class ConsistVehicle:
    name: str | None = None
    class_name: str | None = None
    role: str | None = None
    train_type: str | None = None
    possessed: bool | None = None
    left_door_open: bool | None = None
    right_door_open: bool | None = None
    open_doors: list[str] | None = None
    position: Vec3 = field(default_factory=Vec3)
    world_position: Vec3 = field(default_factory=Vec3)
    map_lon: float | None = None
    map_lat: float | None = None
    rotation: Vec3 = field(default_factory=Vec3)
    headlights_on: bool | None = None
    headlight_state: int | None = None
    tail_lights_on: bool | None = None
    saloon_light_on: bool | None = None
    cab_light_on: bool | None = None
    vehicle_number: str | None = None
    destination: str | None = None
    route_code: str | None = None
    render_position: Vec3 = field(default_factory=Vec3)
    render_rotation: Vec3 = field(default_factory=Vec3)

    @classmethod
    def from_dict(cls, payload: dict[str, Any] | None) -> "ConsistVehicle":
        raw = payload or {}
        return cls(
            name=_as_str(raw.get("name")),
            class_name=_as_str(raw.get("class_name")),
            role=_as_str(raw.get("role")),
            train_type=_as_str(raw.get("train_type")),
            possessed=_as_bool(raw.get("possessed")),
            left_door_open=_as_bool(raw.get("left_door_open")),
            right_door_open=_as_bool(raw.get("right_door_open")),
            open_doors=_open_doors(raw.get("open_doors")),
            position=Vec3.from_dict(raw.get("position")),
            world_position=Vec3.from_dict(raw.get("world_position")),
            map_lon=_as_float(raw.get("map_lon")),
            map_lat=_as_float(raw.get("map_lat")),
            rotation=Vec3.from_dict(raw.get("rotation")),
            headlights_on=_as_bool(raw.get("headlights_on")),
            headlight_state=_as_int(raw.get("headlight_state")),
            tail_lights_on=_as_bool(raw.get("tail_lights_on")),
            saloon_light_on=_as_bool(raw.get("saloon_light_on")),
            cab_light_on=_as_bool(raw.get("cab_light_on")),
            vehicle_number=_as_str(raw.get("vehicle_number")),
            destination=_as_str(raw.get("destination")),
            route_code=_as_str(raw.get("route_code")),
            render_position=Vec3.from_dict(raw.get("render_position")),
            render_rotation=Vec3.from_dict(raw.get("render_rotation")),
        )


def _held(raw: Any) -> list[float] | None:
    return _numbers(raw, 3)


def announcement(raw: Any) -> list[Any] | None:
    if (not isinstance(raw, list) or len(raw) != 2 or not isinstance(raw[0], str) or not 0 < len(raw[0]) <= 64
            or type(raw[1]) is not int or not 0 < raw[1] < 2 ** 53):
        return None
    return raw


def _numbers(raw: Any, count: int) -> list[float] | None:
    if not isinstance(raw, list) or len(raw) != count:
        return None
    values = [_as_float(value) for value in raw]
    return None if None in values else values  # type: ignore[return-value]


def _torch(raw: Any) -> dict[str, float] | None:
    values = {key: _as_float(raw.get(key)) for key in ("light", "pitch", "yaw")} if isinstance(raw, dict) else {}
    return values if values and None not in values.values() else None  # type: ignore[return-value]


@dataclass
class PlayerAvatarTelemetry:
    """One remotely rendered player, separate from any controlled train."""

    name: str | None = None
    class_name: str | None = None
    mode: str | None = None
    is_in_train: bool | None = None
    is_sitting: bool | None = None
    # The position stays the one of a standing player.
    is_crouching: bool | None = None
    position: Vec3 = field(default_factory=Vec3)
    rotation: Vec3 = field(default_factory=Vec3)
    # The torch in hand: light in percent, pitch, and yaw from the view.
    torch: dict[str, float] | None = None

    @classmethod
    def from_dict(cls, payload: dict[str, Any] | None) -> "PlayerAvatarTelemetry":
        raw = payload or {}
        return cls(
            name=_as_str(raw.get("name")),
            class_name=_as_str(raw.get("class_name")),
            mode=_as_str(raw.get("mode")),
            is_in_train=_as_bool(raw.get("is_in_train")),
            is_sitting=_as_bool(raw.get("is_sitting")),
            is_crouching=_as_bool(raw.get("is_crouching")),
            position=Vec3.from_dict(raw.get("position")),
            rotation=Vec3.from_dict(raw.get("rotation")),
            torch=_torch(raw.get("torch")),
        )


@dataclass
class HudTelemetry:
    speed_text: str | None = None
    limit_text: str | None = None
    station_text: str | None = None
    passengers_text: str | None = None
    ars_text: str | None = None

    @classmethod
    def from_dict(cls, payload: dict[str, Any] | None) -> "HudTelemetry":
        raw = payload or {}
        return cls(
            speed_text=_as_str(raw.get("speed_text")),
            limit_text=_as_str(raw.get("limit_text")),
            station_text=_as_str(raw.get("station_text")),
            passengers_text=_as_str(raw.get("passengers_text")),
            ars_text=_as_str(raw.get("ars_text")),
        )


@dataclass
class TimetableTelemetry:
    station_name: str | None = None
    starting_station: str | None = None
    terminal_current: str | None = None
    direction_smer1: bool | None = None
    arrival_time: str | None = None
    departure_time: str | None = None
    delay_score: float | None = None
    arrivals: dict[str, str] = field(default_factory=dict)
    departures: dict[str, str] = field(default_factory=dict)
    delays: dict[str, str] = field(default_factory=dict)

    @classmethod
    def from_dict(cls, payload: dict[str, Any] | None) -> "TimetableTelemetry":
        raw = payload or {}
        return cls(
            station_name=_as_str(raw.get("station_name")),
            starting_station=_as_str(raw.get("starting_station")),
            terminal_current=_as_str(raw.get("terminal_current")),
            direction_smer1=_as_bool(raw.get("direction_smer1")),
            arrival_time=_as_str(raw.get("arrival_time")),
            departure_time=_as_str(raw.get("departure_time")),
            delay_score=_as_float(raw.get("delay_score")),
            arrivals={str(k): str(v) for k, v in (raw.get("arrivals") or {}).items()},
            departures={str(k): str(v) for k, v in (raw.get("departures") or {}).items()},
            delays={str(k): str(v) for k, v in (raw.get("delays") or {}).items()},
        )


@dataclass
class ClockTelemetry:
    current_time: str | None = None
    metro_open: bool | None = None

    @classmethod
    def from_dict(cls, payload: dict[str, Any] | None) -> "ClockTelemetry":
        raw = payload or {}
        return cls(
            current_time=_as_str(raw.get("current_time")),
            metro_open=_as_bool(raw.get("metro_open")),
        )


def player_stats(values: Any) -> dict[str, int]:
    if not isinstance(values, dict):
        return {}
    numbers = {key: values.get(key) for key in ("level", "experience", "money")}
    return {key: int(value) for key, value in numbers.items()
            if type(value) in (int, float) and abs(value) < 2**31}


@dataclass
class TelemetrySnapshot:
    schema: str
    source: str
    timestamp_ms: int
    connected: bool
    train: TrainTelemetry = field(default_factory=TrainTelemetry)
    trains: list[TrainTelemetry] = field(default_factory=list)
    consist: list[ConsistVehicle] = field(default_factory=list)
    hud: HudTelemetry = field(default_factory=HudTelemetry)
    timetable: TimetableTelemetry = field(default_factory=TimetableTelemetry)
    clock: ClockTelemetry = field(default_factory=ClockTelemetry)
    player_name: str | None = None
    # Level, experience and money of the player, as the game keeps them.
    player_stats: dict[str, int] = field(default_factory=dict)
    player_avatar: PlayerAvatarTelemetry = field(default_factory=PlayerAvatarTelemetry)
    notes: list[str] = field(default_factory=list)
    multiplayer_train_owned: bool | None = None
    avatar_timestamp_ms: int | None = None
    world_id: str | None = None
    events: list[str] | None = None
    crash: dict[str, Any] | None = None
    ride: dict[str, Any] | None = None
    # Looks and cars of the people in the own train, then the people sitting or
    # standing in it and those just boarding or leaving, as flat numbers.
    passengers: dict[str, Any] | None = None
    riders: list[Any] | None = None
    walkers: list[Any] | None = None
    # The station of the player and the looks of the people this game has in
    # it, then those people as flat numbers.
    crowd: dict[str, Any] | None = None
    people: list[Any] | None = None
    # The spray can in hand: pitch, yaw from the view, and 1 while it sprays;
    # or 2 while it is shaken; with the marker 4, 5 while it writes and
    # 6 while it is shaken; then the newest painting with its own number.
    spray: list[float] | None = None
    paint: dict[str, Any] | None = None
    # The hand-held radio: pitch, yaw from the view, and 1 while its player speaks.
    handset: list[float] | None = None
    # Number of the mushroom that turned this player into one.
    mushroom: int | None = None
    # The game this player plays on the television: level, run and moves.
    tv: dict[str, Any] | None = None
    dispatch: dict[str, Any] | None = None
    brno_note: dict[str, Any] | None = None
    # The painting this player is washing off in Brno: id and the part that is left. Then
    # the vest and the bucket: 1 worn, 2 while scrubbing.
    scrub: dict[str, Any] | None = None
    chore: int | None = None
    brno_organ: dict[str, Any] | None = None
    # When this player started the fireworks, in the time of the room.
    fireworks: int | None = None
    # The language of the game.
    language: str | None = None
    messages: list[dict[str, Any]] = field(default_factory=list)
    # What this player has said into the radio of the cab, with own numbers.
    radio: list[dict[str, Any]] = field(default_factory=list)
    signals: dict[str, int] = field(default_factory=dict)
    # Routes set by the dispatcher of this game: {signal: [version, aspect]}.
    signal_changes: dict[str, Any] = field(default_factory=dict)
    # Section of the line every train of this game is in, by train number, and
    # the track layouts where its dispatcher is just setting a route.
    sections: dict[str, int] = field(default_factory=dict)
    # Signal the front of the own train has passed while its end has not.
    head: int | None = None
    # The way back to the depot opened for the own train, see ghost_depot.lua.
    depot: dict[str, Any] | None = None
    routing: list[str] = field(default_factory=list)
    # The layouts this player needs for a route, see routes.py. ``None`` from an older SDK.
    claims: list[str] | None = None
    # Which train the own one is, so that no other is ever taken away instead; see vanish.py.
    train_key: str | None = None
    gates: dict[str, bool] = field(default_factory=dict)
    gate_changes: dict[str, list[int | bool]] = field(default_factory=dict)

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)

    @classmethod
    def from_dict(cls, payload: dict[str, Any]) -> "TelemetrySnapshot":
        return cls(
            schema=str(payload.get("schema") or "bis.telemetry.v1"),
            source=str(payload.get("source") or "unknown"),
            timestamp_ms=int(payload.get("timestamp_ms") or 0),
            connected=bool(_as_bool(payload.get("connected"))),
            train=TrainTelemetry.from_dict(payload.get("train") or {}),
            trains=[TrainTelemetry.from_dict(item) for item in (payload.get("trains") or [])],
            consist=[ConsistVehicle.from_dict(item) for item in (payload.get("consist") or [])],
            hud=HudTelemetry.from_dict(payload.get("hud") or {}),
            timetable=TimetableTelemetry.from_dict(payload.get("timetable") or {}),
            clock=ClockTelemetry.from_dict(payload.get("clock") or {}),
            player_name=_as_str(payload.get("player_name")),
            player_stats=player_stats(payload.get("player_stats")),
            player_avatar=PlayerAvatarTelemetry.from_dict(payload.get("player_avatar")),
            notes=[str(n) for n in (payload.get("notes") or [])],
            multiplayer_train_owned=_as_bool(payload.get("multiplayer_train_owned")),
            avatar_timestamp_ms=_as_int(payload.get("avatar_timestamp_ms")),
            world_id=_as_str(payload.get("world_id")),
            events=[str(item) for item in payload["events"]] if isinstance(payload.get("events"), list) else None,
            crash=dict(payload["crash"]) if isinstance(payload.get("crash"), dict) else None,
            ride=dict(payload["ride"]) if isinstance(payload.get("ride"), dict) else None,
            passengers=dict(payload["passengers"]) if isinstance(payload.get("passengers"), dict) else None,
            riders=list(payload["riders"]) if isinstance(payload.get("riders"), list) else None,
            walkers=list(payload["walkers"]) if isinstance(payload.get("walkers"), list) else None,
            crowd=dict(payload["crowd"]) if isinstance(payload.get("crowd"), dict) else None,
            people=list(payload["people"]) if isinstance(payload.get("people"), list) else None,
            spray=_held(payload.get("spray")),
            handset=_held(payload.get("handset")),
            paint=dict(payload["paint"]) if isinstance(payload.get("paint"), dict) else None,
            mushroom=payload["mushroom"] if type(payload.get("mushroom")) is int else None,
            tv=dict(payload["tv"]) if isinstance(payload.get("tv"), dict) else None,
            dispatch=dict(payload["dispatch"]) if isinstance(payload.get("dispatch"), dict) else None,
            scrub=dict(payload["scrub"]) if isinstance(payload.get("scrub"), dict) else None,
            chore=payload["chore"] if payload.get("chore") in (1, 2) and type(payload["chore"]) is int else None,
            brno_note=dict(payload["brno_note"]) if isinstance(payload.get("brno_note"), dict) else None,
            brno_organ=dict(payload["brno_organ"]) if isinstance(payload.get("brno_organ"), dict) else None,
            fireworks=payload["fireworks"] if type(payload.get("fireworks")) is int else None,
            language=known(payload.get("language")),
            messages=[item for item in payload["messages"] if isinstance(item, dict)][:16]
            if isinstance(payload.get("messages"), list) else [],
            radio=[item for item in payload["radio"] if isinstance(item, dict)][:16]
            if isinstance(payload.get("radio"), list) else [],
            signals=dict(payload["signals"]) if isinstance(payload.get("signals"), dict) else {},
            signal_changes=dict(payload["signal_changes"]) if isinstance(payload.get("signal_changes"), dict) else {},
            head=payload["head"] if type(payload.get("head")) is int else None,
            depot=dict(payload["depot"]) if isinstance(payload.get("depot"), dict) else None,
            sections=dict(payload["sections"]) if isinstance(payload.get("sections"), dict) else {},
            routing=list(payload["routing"]) if isinstance(payload.get("routing"), list) else [],
            claims=list(payload["claims"]) if isinstance(payload.get("claims"), list) else None,
            train_key=_as_str(payload.get("train_key")),
            gates=dict(payload["gates"]) if isinstance(payload.get("gates"), dict) else {},
            gate_changes=dict(payload["gate_changes"]) if isinstance(payload.get("gate_changes"), dict) else {},
        )
