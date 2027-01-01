from __future__ import annotations

import bisect
import ctypes
import ctypes.wintypes as w
import math
import struct
import threading
import time
from typing import Any

from .i18n import text
from .mapdata import world_to_lonlat
from .model import (
    ClockTelemetry,
    ConsistVehicle,
    HudTelemetry,
    PlayerAvatarTelemetry,
    TelemetrySnapshot,
    TimetableTelemetry,
    TrainTelemetry,
    Vec3,
    cm_s_to_km_h,
    player_stats,
)

PROCESS_VM_READ = 0x0010
PROCESS_QUERY_INFORMATION = 0x0400
TH32CS_SNAPPROCESS = 0x00000002
TH32CS_SNAPMODULE = 0x00000008 | 0x00000010
MEM_COMMIT = 0x1000
PAGE_GUARD = 0x100
SHIPPING_EXE = "backinservice-win64-shipping.exe"
FNAME_POOL_RVA = 0x8856948
# Back in Service build 25714832, UE 5.5.4: FTransform3d on USceneComponent.
COMPONENT_TO_WORLD_OFFSET = 0x1D0
OUTER_OFFSET, WORLD_BYTES = 0x20, 0x1000
BODY_ABOVE_TRACK_CM = 15.0  # measured the same on the Ečs and the 81-71
COMPONENT_FLAGS = {"bVisible", "bIsActive"}
TRAIN_CLASSES = {
    "BP_Train_8171_C",
    "BP_Train_8172_C",
    "BP_Train_Master_TM_NewOVRDRW_V2_C",
    "BP_train_master_BASE_C",
}
WAGON_CLASSES = {
    "BP_Train_8171_vagon_C",
}
SCAN_CLASSES = (
    "playerController_C",
    "GLOBAL_TIME_C",
    "timetable_C",
    "BP_Train_8171_C",
    "BP_Train_8172_C",
    "BP_Train_Master_TM_NewOVRDRW_V2_C",
    "BP_Train_8171_vagon_C",
)
TRAIN_SPEED_FIELDS = {
    "Speed": "speed",
    "current_speed": "current_speed",
    "AbsoluteSpeed": "absolute_speed",
}
HOOT_S = 0.25  # the shortest hoot for the other players
# What else the game plays in the driven car: the component, its bit for the others and
# whether it is only a short click, which has to last long enough to get to them. The air
# and the brake handle play more recordings, each with a bit of its own (``_cab_sound``).
CAB_SOUNDS = (
    ("ARSalert", 1, False), ("bzucak_aler", 2, False), ("hasler_bern", 4, False), ("air", 8, False),
    ("crash_sound", 64, True), ("lever_sound", 128, True), ("pneumatic_lever_sound", 256, True),
    ("button_press", 512, True), ("button_press_out", 512, True), ("sitdown_sound", 1024, True),
)
TRAIN_FLOATS = {
    "speedLIMIT": "speed_limit",
    "trakcni_napeti": "traction_voltage",
    "napeti_kabiny": "cabin_voltage",
    "hlavni_potrubi": "main_pipe",
    "brake_pressure": "brake_pressure",
    "pneumaticka_brzda": "pneumatic_brake",
    "parkovaci_brzda": "parking_brake_value",
    "camshaft_hodnota_stupne": "camshaft_value",
    "vykon": "power",
    "current_spline_length_front": "spline_length_front",
    "current_spline_length_back": "spline_length_back",
    "Front Whell Distance": "wheel_distance_front",
    "Back Whell Distance": "wheel_distance_back",
}
TRAIN_FLOATS32 = {
    "Distance Detect Front": "distance_detect_front",
    "Distance Detect Back": "distance_detect_back",
}
TRAIN_BOOLS = {
    "isReverse?": "reverse",
    "is Brake?": "braking",
    "parking brake on?": "parking_brake",
    "is Door Open?": "door_open",
    "IsLeftDoorOpen?": "left_door_open",
    "IsRightDoorOpen?": "right_door_open",
    "smer1": "direction_smer1",
    "Service Ride": "service_ride",
    "ARSspeedOK": "ars_speed_ok",
    "ARSwarning": "ars_warning",
    "isPossess?": "possessed",
    "CabinON?": "cabin_on",
    "zpatecka": "reverse_lever",
    "isHeadLight_ON?": "headlights_on",
    "ARSneutral": "ars_neutral",
    "ARSfail": "ars_fail",
    "ARSreset": "ars_reset",
    "ARS_override_on": "ars_override",
    "Konecna?": "is_terminal",
}
TRAIN_INTS = {
    "pocet_vagonu": "wagon_count",
    "CamshaftStepping_step": "camshaft_step",
    "thrust_state": "thrust_state",
    "Station Type": "station_type",
    "camshaft_target_step": "camshaft_target_step",
}
TRAIN_NAMES = {
    "StaniceID": "station_id",
    "LastStanice": "last_station",
    "konecna1": "terminal_1",
    "konecna2": "terminal_2",
    "Konecna1": "terminal_1",
    "Konecna2": "terminal_2",
    "evidencni_cislo": "evc",
    "Vevc Given": "vehicle_number",
}


Point = tuple[float, float, float]
SplineKey = tuple[Point, Point, Point, int]  # place, arriving and leaving tangent, interpolation


def between_keys(start: SplineKey, end: SplineKey, t: float) -> Point:
    if start[3] == 0:  # CIM_Linear
        return tuple(start[0][i] + (end[0][i] - start[0][i]) * t for i in range(3))
    t2, t3 = t * t, t * t * t
    return tuple(
        (2 * t3 - 3 * t2 + 1) * start[0][i] + (t3 - 2 * t2 + t) * start[2][i]
        + (t3 - t2) * end[1][i] + (3 * t2 - 2 * t3) * end[0][i]
        for i in range(3)
    )


def point_by_table(keys: list[SplineKey], table: list[tuple[float, float]], distance: float) -> Point:
    """The place in a distance, by the table the game itself uses for the trains.

    Its rows are a distance and the matching position between the points, in
    whole numbers at the points. Straight lines in place of the curve would put
    a car up to 16 cm aside in a bend, and swing it from side to side.
    """
    index = bisect.bisect_right(table, distance, key=lambda row: row[0])
    if index <= 0:
        return keys[0][0]
    if index >= len(table):
        return keys[-1][0]
    (before, start), (after, end) = table[index - 1], table[index]
    place = start + (end - start) * (distance - before) / (after - before)
    at = min(int(place), len(keys) - 2)
    return between_keys(keys[at], keys[at + 1], place - at)


def world_time_offset(before: bytes, after: bytes, elapsed: float) -> int | None:
    """Where a world keeps its times: with pauses and without, real and of the sound, one after another."""
    if len(before) != len(after):
        return None
    for offset in range(0, len(before) - 31, 8):
        old, new = struct.unpack_from("<4d", before, offset), struct.unpack_from("<4d", after, offset)
        if (all(0 < a < 1e7 and abs(b - a - elapsed) < 0.25 for a, b in zip(old, new))
                and new[0] <= new[1] + 1e-6 and new[0] <= new[2] + 1e-6):
            return offset
    return None


def sound_table(table: list[tuple[float, float]], points: int) -> bool:
    return (len(table) > 1 and table[0] == (0.0, 0.0) and table[-1][1] == points - 1
            and all(a[0] < b[0] and a[1] < b[1] for a, b in zip(table, table[1:])))


def spline_curve(keys: list[SplineKey], steps: int = 16) -> list[Point]:
    """The curve the game leads through the points of a track.

    Straight lines between the points would cut the bends by tens of metres.
    """
    curve = [keys[0][0]]
    for start, end in zip(keys, keys[1:]):
        if start[3] == 0:  # CIM_Linear
            curve.append(end[0])
            continue
        curve.extend(between_keys(start, end, step / steps) for step in range(1, steps + 1))
    return curve


def car_center(on_track: Vec3, body: Vec3) -> Vec3:
    """Where the map draws a car.

    The place on the track belongs to its front bogie, nearly 7 m from the
    centre, on either side of it. The body of a train far from the player can
    be left behind by the game; then the track is right.
    """
    if on_track.x is None or on_track.y is None:
        return body
    if body.x is None or body.y is None or math.hypot(body.x - on_track.x, body.y - on_track.y) > 1500:
        return on_track
    return body


def body_on_track(front: Vec3, back: Vec3, body: Vec3, rotation: Vec3, above: float) -> tuple[Vec3, Vec3]:
    """The body of a car from its two bogies.

    The game hardly moves the body of a car that nobody on this computer sees,
    for a driver in the cab that is every car but the first. Other players
    would see such cars stand and jump. The middle between the bogies is where
    the game itself puts a body, to a millimetre.
    """
    values = (front.x, front.y, front.z, back.x, back.y, back.z)
    if any(value is None for value in values):
        return body, rotation
    dx, dy, dz = front.x - back.x, front.y - back.y, front.z - back.z
    length = math.hypot(dx, dy)
    if not 900 < length < 1800:  # the bogies are 13.2 to 13.6 m apart; not a sound reading
        return body, rotation
    place = Vec3((front.x + back.x) / 2, (front.y + back.y) / 2, (front.z + back.z) / 2 + above)
    # Only the body leans in a curve. The lean changes slowly, an older one will do.
    near = body.x is not None and body.y is not None and math.hypot(body.x - place.x, body.y - place.y) < 3000
    lean = rotation.z if near and rotation.z is not None else 0.0
    return place, Vec3(math.degrees(math.atan2(dz, length)), math.degrees(math.atan2(dy, dx)), lean)


def point_on_curve(points: list[Point], distances: list[float], distance: float) -> Point:
    if distance <= 0:
        return points[0]
    index = bisect.bisect_left(distances, distance)
    if index >= len(points):
        return points[-1]
    start, end = points[index - 1], points[index]
    length = distances[index] - distances[index - 1]
    t = (distance - distances[index - 1]) / length if length else 0.0
    return tuple(start[i] + (end[i] - start[i]) * t for i in range(3))


class PROCESSENTRY32W(ctypes.Structure):
    _fields_ = [
        ("dwSize", w.DWORD),
        ("cntUsage", w.DWORD),
        ("th32ProcessID", w.DWORD),
        ("th32DefaultHeapID", ctypes.c_size_t),
        ("th32ModuleID", w.DWORD),
        ("cntThreads", w.DWORD),
        ("th32ParentProcessID", w.DWORD),
        ("pcPriClassBase", ctypes.c_long),
        ("dwFlags", w.DWORD),
        ("szExeFile", w.WCHAR * 260),
    ]


class MODULEENTRY32W(ctypes.Structure):
    _fields_ = [
        ("dwSize", w.DWORD),
        ("th32ModuleID", w.DWORD),
        ("th32ProcessID", w.DWORD),
        ("GlblcntUsage", w.DWORD),
        ("ProccntUsage", w.DWORD),
        ("modBaseAddr", ctypes.c_void_p),
        ("modBaseSize", w.DWORD),
        ("hModule", w.HMODULE),
        ("szModule", w.WCHAR * 256),
        ("szExePath", w.WCHAR * 260),
    ]


class MEMORY_BASIC_INFORMATION(ctypes.Structure):
    _fields_ = [
        ("BaseAddress", ctypes.c_ulonglong),
        ("AllocationBase", ctypes.c_ulonglong),
        ("AllocationProtect", w.DWORD),
        ("PartitionId", w.WORD),
        ("RegionSize", ctypes.c_ulonglong),
        ("State", w.DWORD),
        ("Protect", w.DWORD),
        ("Type", w.DWORD),
    ]


def decode_fname_entry(data: bytes, offset: int) -> tuple[str, int] | None:
    if offset + 2 > len(data):
        return None
    header = struct.unpack_from("<H", data, offset)[0]
    wide = header & 1
    length = header >> 6
    if length == 0 or length > 1024:
        return None
    nbytes = length * (2 if wide else 1)
    raw = data[offset + 2 : offset + 2 + nbytes]
    if len(raw) < nbytes:
        return None
    try:
        name = raw.decode("utf-16le" if wide else "utf-8")
    except UnicodeDecodeError:
        return None
    consumed = 2 + nbytes
    if consumed % 2:
        consumed += 1
    return name, consumed


def format_timespan(ticks: int) -> str:
    total = ticks // 10_000_000
    return f"{(total // 3600) % 24:02d}:{(total // 60) % 60:02d}:{total % 60:02d}"


def usable_text(text: str | None) -> str | None:
    if not text:
        return None
    if not any(ch.isalnum() for ch in text):
        return None
    if not all(ch.isprintable() for ch in text):
        return None
    if any(0xE000 <= ord(ch) <= 0xF8FF for ch in text):
        return None
    return text


def align_consist_position(location: Vec3, references: list[Vec3]) -> Vec3:
    if location.x is None or location.y is None:
        return location
    refs = [item for item in references if item.x is not None and item.y is not None]
    if not refs:
        return location

    def nearest(point: Vec3) -> float:
        return min((point.x - item.x) ** 2 + (point.y - item.y) ** 2 for item in refs)

    flipped = Vec3(x=-location.x, y=-location.y, z=location.z)
    if nearest(flipped) < nearest(location):
        return flipped
    return location


def train_type_for(class_name: str | None) -> str | None:
    if not class_name:
        return None
    if "8171" in class_name or "8172" in class_name:
        return "81-71"
    if "Master_TM" in class_name or class_name == "BP_train_master_BASE_C":
        return "Ečs"
    return None


def order_consist(vehicles: list[ConsistVehicle], offsets: list[float | None]) -> list[ConsistVehicle]:
    """Order the cars by their distance along the track from the leading one.

    The game's Vagons array can start with a middle car. The distances do not
    depend on where the train is, so the order holds in curves as well.
    """
    if any(value is None or not math.isfinite(value) for value in offsets) or len(set(offsets)) != len(vehicles):
        return vehicles
    order = sorted(range(len(vehicles)), key=lambda index: offsets[index])
    if abs(offsets[order[-1]]) < abs(offsets[order[0]]):
        order.reverse()
    return [vehicles[index] for index in order]


def annotate_consist(vehicles: list[ConsistVehicle]) -> list[ConsistVehicle]:
    # Expects the cars as they follow each other. Sorting them by whichever
    # world-space axis happens to be dominant reorders every car when a train
    # rounds a bend, which makes replicated mesh slots cross and snap.
    possessed_index = next((i for i, item in enumerate(vehicles) if item.possessed), None)
    if possessed_index is not None and possessed_index > (len(vehicles) - 1) / 2:
        vehicles.reverse()
    consist_type = next(
        (train_type_for(item.class_name) for item in vehicles if train_type_for(item.class_name)),
        None,
    )
    for index, item in enumerate(vehicles):
        item.train_type = train_type_for(item.class_name) or consist_type
        if item.class_name and "vagon" in item.class_name.lower():
            item.role = "wagon"
        elif item.train_type == "Ečs" and 0 < index < len(vehicles) - 1:
            item.role = "wagon"
        else:
            item.role = "cab"
    return vehicles


def find_shipping_pid() -> int | None:
    k32 = ctypes.WinDLL("kernel32", use_last_error=True)
    k32.CreateToolhelp32Snapshot.restype = w.HANDLE
    snap = k32.CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0)
    if snap == w.HANDLE(-1).value:
        return None
    try:
        entry = PROCESSENTRY32W()
        entry.dwSize = ctypes.sizeof(PROCESSENTRY32W)
        ok = k32.Process32FirstW(snap, ctypes.byref(entry))
        while ok:
            if entry.szExeFile.lower() == SHIPPING_EXE:
                return int(entry.th32ProcessID)
            ok = k32.Process32NextW(snap, ctypes.byref(entry))
    finally:
        k32.CloseHandle(snap)
    return None


def process_info(pid: int) -> tuple[str, float] | None:
    """Path of the program and the time it started, in seconds since 1970."""
    k32 = ctypes.WinDLL("kernel32", use_last_error=True)
    k32.OpenProcess.restype = w.HANDLE
    k32.OpenProcess.argtypes = [w.DWORD, w.BOOL, w.DWORD]
    k32.CloseHandle.argtypes = [w.HANDLE]
    k32.QueryFullProcessImageNameW.argtypes = [w.HANDLE, w.DWORD, w.LPWSTR, ctypes.POINTER(w.DWORD)]
    k32.GetProcessTimes.argtypes = [w.HANDLE] + [ctypes.POINTER(w.FILETIME)] * 4
    handle = k32.OpenProcess(0x1000, False, pid)  # PROCESS_QUERY_LIMITED_INFORMATION
    if not handle:
        return None
    try:
        size = w.DWORD(32768)
        name = ctypes.create_unicode_buffer(size.value)
        created, *others = (w.FILETIME() for _ in range(4))
        if not k32.QueryFullProcessImageNameW(handle, 0, name, ctypes.byref(size)):
            return None
        if not k32.GetProcessTimes(handle, ctypes.byref(created), *map(ctypes.byref, others)):
            return None
        ticks = (created.dwHighDateTime << 32) | created.dwLowDateTime
        return name.value, ticks / 1e7 - 11644473600
    finally:
        k32.CloseHandle(handle)


class LiveReader:
    def __init__(self) -> None:
        self.k32 = ctypes.WinDLL("kernel32", use_last_error=True)
        self.k32.ReadProcessMemory.argtypes = [
            w.HANDLE,
            ctypes.c_ulonglong,
            ctypes.c_void_p,
            ctypes.c_size_t,
            ctypes.POINTER(ctypes.c_size_t),
        ]
        self.k32.ReadProcessMemory.restype = w.BOOL
        self.k32.VirtualQueryEx.argtypes = [
            w.HANDLE,
            ctypes.c_ulonglong,
            ctypes.POINTER(MEMORY_BASIC_INFORMATION),
            ctypes.c_size_t,
        ]
        self.k32.VirtualQueryEx.restype = ctypes.c_size_t
        self.k32.CreateToolhelp32Snapshot.restype = w.HANDLE
        self.handle = None
        self.pid: int | None = None
        self.base = 0
        self.image_size = 0
        self.fnames: dict[int, str] = {}
        self.name_to_index: dict[str, int] = {}
        self.pool_block = -1
        self.pool_cursor = -1
        self.pool_read = (0, 0)  # block and offset up to which the names are known
        self.props_cache: dict[int, dict[str, tuple[int, int]]] = {}
        self._world_time_offset: int | None = None
        self._world_before: tuple[int, float, bytes] | None = None
        self.flag_bits: dict[tuple[int, str], tuple[int, int]] = {}
        self.player_controller = 0
        self.clock_actor = 0
        self.timetable_actor = 0
        self.train_actors: list[int] = []
        # More trains are read one after another, so each has its own.
        self.hooted: dict[int, float] = {}  # when the horn of a train was heard last
        self.speakers: dict[int, dict[str, Any]] = {}  # what is announced in a train
        self.cab_sounds: dict[int, dict[str, dict[str, Any]]] = {}
        self.last_scan = 0.0
        self.spline_cache: dict[int, dict[str, Any]] = {}
        self._front_spline_actor = 0
        self._front_spline_name: str | None = None
        self._lock = threading.Lock()

    def close(self) -> None:
        if self.handle:
            self.k32.CloseHandle(self.handle)
        self.handle = None
        self.pid = None

    def read(self, addr: int, size: int) -> bytes:
        if not self.handle or addr <= 0 or size <= 0:
            return b""
        buf = (ctypes.c_char * size)()
        got = ctypes.c_size_t(0)
        ok = self.k32.ReadProcessMemory(self.handle, addr, buf, size, ctypes.byref(got))
        return bytes(buf[: got.value]) if ok else b""

    def u64(self, addr: int) -> int:
        data = self.read(addr, 8)
        return struct.unpack("<Q", data)[0] if len(data) == 8 else 0

    def i32(self, addr: int) -> int | None:
        data = self.read(addr, 4)
        return struct.unpack("<i", data)[0] if len(data) == 4 else None

    def f64(self, addr: int) -> float | None:
        data = self.read(addr, 8)
        return struct.unpack("<d", data)[0] if len(data) == 8 else None

    def f32(self, addr: int) -> float | None:
        data = self.read(addr, 4)
        return struct.unpack("<f", data)[0] if len(data) == 4 else None

    def u8(self, addr: int) -> int | None:
        data = self.read(addr, 1)
        return data[0] if data else None

    def snapshot(self) -> TelemetrySnapshot:
        with self._lock:
            return self._snapshot()

    def snapshot_for_train(self, address: int) -> TelemetrySnapshot:
        # UE4SS already found the local actor. Only read its consist here;
        # refreshing the full process inventory can take several seconds.
        with self._lock:
            return self._snapshot(train_address=address)

    def world_on_spline(self, spline_name: str | None, distance: float | None) -> Vec3:
        with self._lock:
            return self._world_on_spline(spline_name, distance)

    def _snapshot(self, train_address: int | None = None) -> TelemetrySnapshot:
        now_ms = int(time.time() * 1000)
        try:
            self._ensure_attached()
        except Exception as exc:  # noqa: BLE001
            self.close()
            return TelemetrySnapshot(
                schema="bis.telemetry.v1",
                source="live",
                timestamp_ms=now_ms,
                connected=False,
                notes=[str(exc)],
            )
        if not self.handle:
            return TelemetrySnapshot(
                schema="bis.telemetry.v1",
                source="live",
                timestamp_ms=now_ms,
                connected=False,
                notes=[text("note.no_game")],
            )
        try:
            self._refresh_names_if_needed()
            if train_address is not None:
                train = self._read_train_actor(train_address)
                timestamp = int(time.time() * 1000)
                consist = self._read_consist(train_address, train_address if train.possessed else 0) if train.class_name else []
                return TelemetrySnapshot(schema="bis.telemetry.v1", source="live", timestamp_ms=timestamp,
                                         connected=train.class_name is not None, train=train, consist=consist)
            self._ensure_objects()
            pawn = self._possessed_pawn()
            train_actor = self._local_train_actor(pawn)
            train = self._read_train_actor(train_actor) if train_actor else TrainTelemetry()
            possessed_train = pawn if self._is_train_actor(pawn) else 0
            now_ms = int(time.time() * 1000)
            consist = self._read_consist(train_actor, possessed_actor=possessed_train) if train_actor else []
            player_avatar = self._read_player_avatar(pawn)
            trains = self._read_all_trains(possessed_train)
            hud = self._read_hud(train_actor) if train_actor else HudTelemetry()
            clock = self._read_clock()
            timetable = self._read_timetable(train)
            player_name = self._read_player_name()
            notes = [
                text("note.speeds"),
                text("note.place"),
                text("note.map"),
                text("note.doors"),
            ]
            if train.class_name is None:
                notes.append(text("note.not_driving"))
            if timetable.station_name is None and not timetable.arrivals:
                notes.append(text("note.no_timetable"))
            connected = train.class_name is not None or clock.current_time is not None or bool(trains)
            return TelemetrySnapshot(
                schema="bis.telemetry.v1",
                source="live",
                timestamp_ms=now_ms,
                connected=connected,
                train=train,
                trains=trains,
                consist=consist,
                hud=hud,
                timetable=timetable,
                clock=clock,
                player_name=player_name,
                player_stats=self._read_player_stats(),
                player_avatar=player_avatar,
                notes=notes,
            )
        except Exception as exc:  # noqa: BLE001
            self.close()
            return TelemetrySnapshot(
                schema="bis.telemetry.v1",
                source="live",
                timestamp_ms=now_ms,
                connected=False,
                notes=[text("note.read_failed", error=exc)],
            )

    def _ensure_attached(self) -> None:
        pid = find_shipping_pid()
        if pid is None:
            self.close()
            raise RuntimeError(text("note.no_game"))
        if self.handle and self.pid == pid:
            if self.read(self.base, 2) == b"MZ":
                return
            self.close()
        handle = self.k32.OpenProcess(PROCESS_VM_READ | PROCESS_QUERY_INFORMATION, False, pid)
        if not handle:
            raise RuntimeError(text("note.no_access"))
        self.handle = handle
        self.pid = pid
        self.base, self.image_size = self._module_base(pid)
        self.props_cache.clear()
        self.player_controller = 0
        self.clock_actor = 0
        self.timetable_actor = 0
        self.train_actors = []
        self._front_spline_actor = 0
        self._front_spline_name = None
        self._load_fnames()

    def _module_base(self, pid: int) -> tuple[int, int]:
        snap = self.k32.CreateToolhelp32Snapshot(TH32CS_SNAPMODULE, pid)
        if snap == w.HANDLE(-1).value:
            raise RuntimeError(text("note.no_modules"))
        try:
            entry = MODULEENTRY32W()
            entry.dwSize = ctypes.sizeof(MODULEENTRY32W)
            ok = self.k32.Module32FirstW(snap, ctypes.byref(entry))
            while ok:
                if entry.szModule.lower() == SHIPPING_EXE:
                    return int(entry.modBaseAddr), int(entry.modBaseSize)
                ok = self.k32.Module32NextW(snap, ctypes.byref(entry))
        finally:
            self.k32.CloseHandle(snap)
        raise RuntimeError(text("note.no_shipping"))

    def _load_fnames(self) -> None:
        self.fnames = {}
        self.name_to_index = {}
        self.pool_read = (0, 0)
        self._read_new_names(*self._pool_end())
        if self.fnames.get(0) != "None":
            raise RuntimeError(text("note.names_layout"))

    def _pool_end(self) -> tuple[int, int]:
        meta = self.read(self.base + FNAME_POOL_RVA, 8)
        if len(meta) != 8:
            raise RuntimeError(text("note.names_unread"))
        block, cursor = struct.unpack("<II", meta)
        if block > 512 or cursor > 0x20000:
            raise RuntimeError(text("note.names_shape"))
        return block, cursor

    def _read_new_names(self, current_block: int, cursor: int) -> None:
        """Adds what the game appended. The pool only grows, and reading all of it takes half a second."""
        first_block, first_offset = self.pool_read
        raw = self.read(self.base + FNAME_POOL_RVA + 8, 8 * (current_block + 1))
        if len(raw) != 8 * (current_block + 1):
            raise RuntimeError(text("note.names_unread"))
        for block_index in range(first_block, current_block + 1):
            start = first_offset if block_index == first_block else 0
            block = struct.unpack_from("<Q", raw, block_index * 8)[0]
            size = cursor if block_index == current_block else 0x20000
            data = self.read(block + start, size - start) if block else b""
            offset = 0
            unread = None
            while offset + 2 <= len(data):
                decoded = decode_fname_entry(data, offset)
                if decoded is None:
                    # The game may be just writing it: try from here next time.
                    unread = offset if unread is None else unread
                    offset += 2
                    continue
                name, consumed = decoded
                index = (block_index << 16) | ((start + offset) >> 1)
                self.fnames[index] = name
                self.name_to_index.setdefault(name, index)
                offset += consumed
            self.pool_read = (block_index, start + (min(offset, len(data)) if unread is None else unread))
        self.pool_block = current_block
        self.pool_cursor = cursor

    def _refresh_names_if_needed(self) -> None:
        end = self._pool_end()
        if end == (self.pool_block, self.pool_cursor):
            return
        if end < (self.pool_block, self.pool_cursor):
            self._load_fnames()
        else:
            self._read_new_names(*end)
        self.props_cache.clear()

    def _uobj(self, addr: int) -> dict[str, Any] | None:
        blob = self.read(addr, 0x28)
        if len(blob) < 0x28:
            return None
        vtable, flags = struct.unpack_from("<QI", blob, 0)
        class_ptr = struct.unpack_from("<Q", blob, 0x10)[0]
        name_index, name_number = struct.unpack_from("<II", blob, 0x18)
        if not (self.base <= vtable < self.base + self.image_size):
            return None
        name = self.fnames.get(name_index, f"#{name_index}")
        if name_number:
            name = f"{name}_{name_number - 1}"
        class_name = None
        if class_ptr:
            class_blob = self.read(class_ptr, 0x20)
            if len(class_blob) >= 0x20:
                class_name = self.fnames.get(struct.unpack_from("<I", class_blob, 0x18)[0])
        return {
            "addr": addr,
            "flags": flags,
            "class_ptr": class_ptr,
            "outer": struct.unpack_from("<Q", blob, OUTER_OFFSET)[0],
            "name": name,
            "class_name": class_name,
        }

    def _class_props(self, class_ptr: int) -> dict[str, tuple[int, int]]:
        cached = self.props_cache.get(class_ptr)
        if cached is not None:
            return cached
        props: dict[str, tuple[int, int]] = {}
        seen: set[int] = set()
        current = class_ptr
        while current and current not in seen:
            seen.add(current)
            blob = self.read(current, 0x58)
            if len(blob) < 0x58:
                break
            super_cls = struct.unpack_from("<Q", blob, 0x40)[0]
            child = struct.unpack_from("<Q", blob, 0x50)[0]
            field = child
            seen_fields: set[int] = set()
            while field and field not in seen_fields:
                seen_fields.add(field)
                field_blob = self.read(field, 0x78)
                if len(field_blob) < 0x48:
                    break
                name = self.fnames.get(struct.unpack_from("<I", field_blob, 0x20)[0])
                offset = struct.unpack_from("<i", field_blob, 0x44)[0]
                size = struct.unpack_from("<i", field_blob, 0x34)[0]
                if name and name not in props:
                    props[name] = (offset, size)
                    if name in COMPONENT_FLAGS and len(field_blob) >= 0x74:
                        # FBoolProperty: ByteOffset and ByteMask of a bitfield.
                        self.flag_bits[(class_ptr, name)] = (offset + field_blob[0x71], field_blob[0x72])
                field = struct.unpack_from("<Q", field_blob, 0x18)[0]
            current = super_cls if super_cls > 0x10000 else 0
        self.props_cache[class_ptr] = props
        return props

    def _component_state(self, actor: int, props: dict[str, tuple[int, int]], name: str) -> tuple[bool, float] | None:
        """Whether a component of the vehicle is shown, and its light intensity."""
        component = self.u64(actor + props[name][0]) if name in props else None
        parsed = self._uobj(component) if component else None
        if not parsed:
            return None
        cprops = self._class_props(parsed["class_ptr"])
        bits = self.flag_bits.get((parsed["class_ptr"], "bVisible"))
        raw = self.u8(component + bits[0]) if bits else None
        if raw is None:
            return None
        intensity = self.f32(component + cprops["Intensity"][0]) if "Intensity" in cprops else None
        return bool(raw & bits[1]), intensity or 0.0

    def _sounding(self, actor: int, props: dict[str, tuple[int, int]], name: str) -> bool:
        component = self.u64(actor + props[name][0]) if name in props else None
        parsed = self._uobj(component) if component else None
        if not parsed:
            return False
        self._class_props(parsed["class_ptr"])
        bits = self.flag_bits.get((parsed["class_ptr"], "bIsActive"))
        return bool(bits and (self.u8(component + bits[0]) or 0) & bits[1])

    def _train_sound(self, actor: int, props: dict[str, tuple[int, int]]) -> list[float] | None:
        """The numbers the game makes the outside sound of the train from.

        The same as in ``sound_engine`` of its trains: volume of the motors,
        braking and turning. The fourth is the horn, 1 while it is held, the fifth
        the air: the pitch of its hiss while it sounds, 2 when the parking brake lets
        go and about 1 when the train stops, otherwise 0. The sixth is ``_cab_sounds``.
        """
        def value(name: str) -> float:
            number = self.f64(actor + props[name][0]) if name in props else None
            return number if number is not None and math.isfinite(number) else 0.0

        wanted = "desired zrychleni/zpomaleni"
        if wanted not in props:
            return None
        load = min(1.0, max(0.25, abs((value(wanted) + 40.0) / 62.5 * 2.0 - 1.0)))
        brake = value("zrychleni/zpomaleni") + 1.5 * value("parkovaci_brzda") + value("pneumaticka_brzda")
        # Nobody knows what the flag says before the first use, so it has to sound too.
        held = "houkacka_released" in props and self.u8(actor + props["houkacka_released"][0]) == 0
        horn = held and (self._sounding(actor, props, "houkacka_entry") or self._sounding(actor, props, "houkacka_loop"))
        # Players far away get a train only about ten times a second: not even the shortest
        # hoot may fall between two messages.
        if horn:
            self.hooted[actor] = time.monotonic()
        elif time.monotonic() - self.hooted.get(actor, -HOOT_S) < HOOT_S:
            horn = True
        return [round(load, 2), round(brake, 2), round(1.5 * value("BoogieTurnAngle"), 2), 1 if horn else 0,
                self._hiss(actor, props), self._cab_sounds(actor, props)]

    def _cab_sounds(self, actor: int, props: dict[str, tuple[int, int]]) -> int:
        """What else sounds in the driven car, one bit for each of ``CAB_SOUNDS``."""
        states, now, mask = self.cab_sounds.setdefault(actor, {}), time.monotonic(), 0
        for name, bit, short in CAB_SOUNDS:
            state = states.setdefault(name, {"used": False, "until": 0.0, "bit": 0})
            on = self._sounding(actor, props, name)
            # Nobody knows what the flag says before the first use: an alarm that would ring
            # for the others all the time is worse than one that starts to with the next.
            state["used"] = state["used"] or not on
            if not state["used"]:
                continue
            if on:
                state["until"], state["bit"] = now + (HOOT_S if short else 0), self._cab_sound(actor, props, name) or bit
            if on or now < state["until"]:
                mask |= state["bit"]
        return mask

    def _cab_sound(self, actor: int, props: dict[str, tuple[int, int]], name: str) -> int | None:
        """The bit of a component that plays more recordings."""
        if name not in ("air", "pneumatic_lever_sound"):
            return None
        component = self.u64(actor + props[name][0])
        parsed = self._uobj(component) if component else None
        inside = self._class_props(parsed["class_ptr"]) if parsed else {}
        wave = self.u64(component + inside["Sound"][0]) if "Sound" in inside else None
        recording = str(((self._uobj(wave) if wave else None) or {}).get("name") or "")
        if name == "pneumatic_lever_sound":
            return 2048 if recording.endswith("_inverse") else 256
        if "release" in recording:
            return 32
        if "suction" not in recording:
            return 8
        volume = self.f32(component + inside["VolumeMultiplier"][0]) if "VolumeMultiplier" in inside else None
        return 4096 if (volume or 0) > 1.5 else 16

    def _hiss(self, actor: int, props: dict[str, tuple[int, int]]) -> float:
        if not self._sounding(actor, props, "hiss"):
            return 0
        component = self.u64(actor + props["hiss"][0])
        parsed = self._uobj(component) if component else None
        pitch = self._class_props(parsed["class_ptr"]).get("PitchMultiplier") if parsed else None
        number = self.f32(component + pitch[0]) if pitch else None
        return round(min(4.0, max(0.1, number)), 2) if number is not None and math.isfinite(number) else 1.0

    def _announcement(self, actor: int, props: dict[str, tuple[int, int]]) -> list[Any] | None:
        """The last announcement in the train: its name in the game and when it began (ms).

        The recordings stay in the game, every player has them there under the same name.
        """
        said = self.speakers.get(actor)
        on = self._sounding(actor, props, "Hlasic")
        component = self.u64(actor + props["Hlasic"][0]) if on else None
        parsed = self._uobj(component) if component else None
        place = self._class_props(parsed["class_ptr"]).get("Sound") if parsed else None
        wave = self.u64(component + place[0]) if place else None
        if said is None:
            # Nobody knows how long it has been playing already.
            self.speakers[actor] = {"wave": wave}
            return None
        # Every playback of a recording is a new copy of it, only the gong is always the same.
        if wave and wave != said["wave"] and (code := self._announcement_code(actor, props, wave)):
            said["told"] = [code, int(time.time() * 1000)]
        said["wave"] = wave
        return said.get("told")

    def _announcement_code(self, actor: int, props: dict[str, tuple[int, int]], wave: int) -> str | None:
        if (self._uobj(wave) or {}).get("name") == "GONG":
            return "GONG"
        if "current_hlaseni" not in props or "Soundpack Out" not in props:
            return None
        original = self.u64(actor + props["current_hlaseni"][0])
        # TMap<FName, USoundWave*>: its elements have 24 bytes, name and wave first.
        header = self.read(actor + props["Soundpack Out"][0], 16)
        data, count, _ = struct.unpack("<Qii", header) if len(header) == 16 else (0, 0, 0)
        if not original or not data or not 0 < count <= 256:
            return None
        table = self.read(data, count * 24)
        for at in range(0, len(table) - 23, 24):
            index, number, target = struct.unpack_from("<IIQ", table, at)
            if target == original and (name := self.fnames.get(index)):
                return f"{name}_{number - 1}" if number else name
        return None

    def _next_speed_limit(self, actor: int, props: dict[str, tuple[int, int]]) -> float | None:
        """Speed blinking on the ARS panel for the next section, in km/h.

        ``last_blink_speed`` keeps its value after the blinking ends, so the
        timeline that drives the lamp decides.
        """
        if "ARS_blinking" not in props or "last_blink_speed" not in props:
            return None
        timeline = self.u64(actor + props["ARS_blinking"][0])
        parsed = self._uobj(timeline) if timeline else None
        inner = self._class_props(parsed["class_ptr"]).get("TheTimeline") if parsed else None
        # FTimeline.PlayingStateTracker: the lowest bit is what IsPlaying()
        # returns, the rest counts the changes. Its bPlaying flag stays unset.
        state = self.u8(timeline + inner[0] + 2) if inner else None
        if not state or not state & 0x01:
            return None
        speed = self.i32(actor + props["last_blink_speed"][0])
        return None if speed is None else float(speed)

    def _read_lights(self, actor: int, props: dict[str, tuple[int, int]]) -> dict[str, Any]:
        """Lights the vehicle really shows right now.

        ``isHeadLight_ON?`` stays true on every car and ``headlight_state``
        keeps its default on trailing cars, so neither describes the lamps.
        """
        low = self._component_state(actor, props, "svetlo_dopredu")
        high = self._component_state(actor, props, "dalkove")
        tail = self._component_state(actor, props, "brzdove_svetlo")
        saloon = self._component_state(actor, props, "doplnkova_shadowoff1")
        cab = self._component_state(actor, props, "cablight")
        lights: dict[str, Any] = {}
        if low is not None:
            lit = low[0] and low[1] > 0.02
            lights["headlight_state"] = 0 if not lit else 2 if high and high[0] and high[1] > 0.001 else 1
            lights["headlights_on"] = lit
        if tail is not None:
            lights["tail_lights_on"] = tail[0]
        if saloon is not None:
            lights["saloon_light_on"] = saloon[0] and saloon[1] > 60.0
        if cab is not None:
            lights["cab_light_on"] = cab[0] and cab[1] > 1.0
        return lights

    def _fname_value(self, addr: int) -> str | None:
        data = self.read(addr, 8)
        if len(data) != 8:
            return None
        index, number = struct.unpack("<II", data)
        name = self.fnames.get(index)
        if not name or name == "None":
            return None
        return f"{name}_{number - 1}" if number else name

    def _ftext_value(self, addr: int) -> str | None:
        pointer = self.u64(addr)
        if not pointer:
            return None
        for history_off in range(0, 0x40, 8):
            chunk = self.read(pointer + history_off, 16)
            if len(chunk) != 16:
                continue
            data_ptr, num, maximum = struct.unpack("<Qii", chunk)
            if data_ptr and 0 < num <= 128 and maximum >= num:
                raw = self.read(data_ptr, num * 2)
                try:
                    text = raw.decode("utf-16le").rstrip("\x00")
                except UnicodeDecodeError:
                    continue
                cleaned = usable_text(text)
                if cleaned:
                    return cleaned
        return None

    def _scan_instances(self, wanted: dict[int, str], limit_s: float = 25.0) -> dict[str, list[int]]:
        found = {name: [] for name in wanted.values()}
        limits = {
            name: 64 if name in TRAIN_CLASSES or name in WAGON_CLASSES else 8
            for name in wanted.values()
        }
        needles = {struct.pack("<I", index): name for index, name in wanted.items()}
        deadline = time.time() + limit_s
        addr = 0
        chunk = 2 * 1024 * 1024
        while addr < 0x00007FFFFFFFFFFF and time.time() < deadline:
            info = MEMORY_BASIC_INFORMATION()
            if not self.k32.VirtualQueryEx(
                self.handle, addr, ctypes.byref(info), ctypes.sizeof(info)
            ):
                break
            writable = info.Protect & 0xCC
            if (
                info.State == MEM_COMMIT
                and writable
                and not (info.Protect & PAGE_GUARD)
                and info.RegionSize
            ):
                offset = 0
                while offset < info.RegionSize:
                    size = min(chunk, info.RegionSize - offset)
                    data = self.read(info.BaseAddress + offset, size)
                    if data:
                        for needle, name in needles.items():
                            cap = limits[name]
                            if len(found[name]) >= cap:
                                continue
                            start = 0
                            while len(found[name]) < cap:
                                pos = data.find(needle, start)
                                if pos < 0:
                                    break
                                abs_i = info.BaseAddress + offset + pos
                                if abs_i % 4 == 0 and pos >= 0x18:
                                    obj = abs_i - 0x18
                                    parsed = self._uobj(obj)
                                    if (
                                        parsed
                                        and parsed["class_name"] == name
                                        and not (parsed["flags"] & 0x10)
                                        and parsed["name"].startswith(name)
                                    ):
                                        found[name].append(obj)
                                start = pos + 4
                    offset += size
            nxt = info.BaseAddress + info.RegionSize
            if nxt <= addr:
                break
            addr = nxt
        return found

    def _ensure_objects(self) -> None:
        pc_ok = self._uobj(self.player_controller) if self.player_controller else None
        clock_ok = self._uobj(self.clock_actor) if self.clock_actor else None
        trains_ok = bool(self.train_actors) and all(self._uobj(addr) for addr in self.train_actors[:3])
        if (
            pc_ok
            and pc_ok.get("class_name") == "playerController_C"
            and clock_ok
            and trains_ok
            and time.time() - self.last_scan < 15.0
        ):
            return
        if self.last_scan and time.time() - self.last_scan < 2.0:
            return
        wanted = {}
        for name in SCAN_CLASSES:
            index = self.name_to_index.get(name)
            if index is not None:
                wanted[index] = name
        found = self._scan_instances(wanted)
        self.last_scan = time.time()
        controllers = found.get("playerController_C") or []
        self.player_controller = controllers[0] if controllers else 0
        clocks = found.get("GLOBAL_TIME_C") or []
        self.clock_actor = clocks[0] if clocks else 0
        tables = found.get("timetable_C") or []
        self.timetable_actor = tables[0] if tables else 0
        trains: list[int] = []
        for name in list(TRAIN_CLASSES) + list(WAGON_CLASSES):
            trains.extend(found.get(name) or [])
        self.train_actors = trains

    def _prop(self, obj: int, class_ptr: int, name: str) -> tuple[int, int] | None:
        return self._class_props(class_ptr).get(name)

    def _read_player_name(self) -> str | None:
        if not self.player_controller:
            return None
        parsed = self._uobj(self.player_controller)
        if not parsed or parsed.get("class_name") != "playerController_C":
            return None
        props = self._class_props(parsed["class_ptr"])
        if "player_name" not in props:
            return None
        return usable_text(self._fname_value(self.player_controller + props["player_name"][0]))

    def _read_player_stats(self) -> dict[str, int]:
        parsed = self._uobj(self.player_controller) if self.player_controller else None
        if not parsed or parsed.get("class_name") != "playerController_C":
            return {}
        props = self._class_props(parsed["class_ptr"])
        return player_stats({
            field: self.i32(self.player_controller + props[name][0])
            for field, name in (("level", "Level"), ("experience", "experience"), ("money", "money")) if name in props
        })

    def _possessed_pawn(self) -> int:
        if not self.player_controller:
            return 0
        pc = self._uobj(self.player_controller)
        if not pc:
            self.player_controller = 0
            return 0
        props = self._class_props(pc["class_ptr"])
        for key in ("AcknowledgedPawn", "Pawn"):
            if key in props:
                pawn = self.u64(self.player_controller + props[key][0])
                if pawn:
                    return pawn
        return 0

    def _is_train_actor(self, actor: int) -> bool:
        parsed = self._uobj(actor) if actor else None
        return bool(parsed and parsed.get("class_name") in TRAIN_CLASSES | WAGON_CLASSES)

    def _root_pose(self, actor: int, props: dict[str, tuple[int, int]], *, unattached: bool = False) -> tuple[Vec3, Vec3]:
        if "RootComponent" not in props:
            return Vec3(), Vec3()
        root = self.u64(actor + props["RootComponent"][0])
        root_obj = self._uobj(root) if root else None
        if not root_obj:
            return Vec3(), Vec3()
        rprops = self._class_props(root_obj["class_ptr"])
        if unattached and ("AttachParent" not in rprops or self.u64(root + rprops["AttachParent"][0])):
            return Vec3(), Vec3()
        location = self._vec3(root + rprops["RelativeLocation"][0]) if "RelativeLocation" in rprops else Vec3()
        rotation = self._vec3(root + rprops["RelativeRotation"][0]) if "RelativeRotation" in rprops else Vec3()
        return location, rotation

    def _actor_location(self, actor: int) -> Vec3:
        parsed = self._uobj(actor) if actor else None
        if not parsed:
            return Vec3()
        return self._root_pose(actor, self._class_props(parsed["class_ptr"]))[0]

    def _train_render_pose(self, actor: int, props: dict[str, tuple[int, int]]) -> tuple[Vec3, Vec3]:
        body_property = props.get("train")
        if body_property is None:
            return self._root_pose(actor, props, unattached=True)
        body = self.u64(actor + body_property[0])
        component = self._uobj(body) if body else None
        if not component or component.get("class_name") != "StaticMeshComponent":
            return Vec3(), Vec3()
        data = self.read(body + COMPONENT_TO_WORLD_OFFSET, 64)
        if len(data) != 64:
            return Vec3(), Vec3()
        x, y, z, w, px, py, pz, _ = struct.unpack("<8d", data)
        norm = x*x + y*y + z*z + w*w
        if not 0.99 < norm < 1.01 or not all(abs(value) < 1e7 for value in (px, py, pz)):
            return Vec3(), Vec3()
        # FQuat::Rotator uses the Unreal pitch/roll signs. The subway geometry
        # stays far from the pitch singularity.
        pitch = math.asin(max(-1.0, min(1.0, 2.0 * (z*x - w*y))))
        yaw = math.atan2(2.0 * (w*z + x*y), 1.0 - 2.0 * (y*y + z*z))
        roll = math.atan2(-2.0 * (w*x + y*z), 1.0 - 2.0 * (x*x + y*y))
        return Vec3(px, py, pz), Vec3(math.degrees(pitch), math.degrees(yaw), math.degrees(roll))

    def _plausible_world(self, point: Vec3) -> bool:
        return point.x is not None and point.y is not None and (abs(point.x) > 1000 or abs(point.y) > 1000)

    def _player_location(self, pawn: int) -> Vec3:
        if not pawn:
            return Vec3()
        if self._is_train_actor(pawn):
            parsed = self._uobj(pawn)
            if parsed:
                world = self._train_world_position(pawn, self._class_props(parsed["class_ptr"]))
                if self._plausible_world(world):
                    return world
        location = self._actor_location(pawn)
        return location if self._plausible_world(location) else Vec3()

    def _read_player_avatar(self, pawn: int) -> PlayerAvatarTelemetry:
        parsed = self._uobj(pawn) if pawn else None
        if not parsed:
            return PlayerAvatarTelemetry()
        props = self._class_props(parsed["class_ptr"])
        class_name = parsed.get("class_name")
        is_train = class_name in TRAIN_CLASSES | WAGON_CLASSES
        if is_train:
            mode = "cab"
        elif class_name == "BP_FirstPersonCharacter_C":
            mode = "onfoot"
        else:
            mode = "unknown"

        position, rotation = self._root_pose(pawn, props, unattached=True)
        if position.x is None:
            position = self._player_location(pawn)

        in_train = None
        sitting = None
        if not is_train:
            if "isInTrain" in props and props["isInTrain"][1] >= 1:
                value = self.u8(pawn + props["isInTrain"][0])
                in_train = None if value is None else bool(value)
            if "IsSitting" in props and props["IsSitting"][1] >= 1:
                value = self.u8(pawn + props["IsSitting"][0])
                sitting = None if value is None else bool(value)
        return PlayerAvatarTelemetry(
            name=parsed.get("name"),
            class_name=class_name,
            mode=mode,
            is_in_train=in_train,
            is_sitting=sitting,
            position=position,
            rotation=rotation,
        )

    def _rendered_train_location(self, actor: int) -> Vec3:
        parsed = self._uobj(actor) if actor else None
        if not parsed or parsed.get("class_name") not in TRAIN_CLASSES:
            return Vec3()
        world = self._train_world_position(actor, self._class_props(parsed["class_ptr"]))
        if self._plausible_world(world):
            return world
        location = self._actor_location(actor)
        return location if self._plausible_world(location) else Vec3()

    def _local_train_actor(self, pawn: int) -> int:
        if self._is_train_actor(pawn):
            return pawn
        player = self._player_location(pawn)
        if player.x is None or player.y is None:
            return 0
        best = 0
        best_dist = None
        for addr in self.train_actors:
            parsed = self._uobj(addr)
            if not parsed or parsed.get("class_name") not in TRAIN_CLASSES:
                continue
            location = self._rendered_train_location(addr)
            if location.x is None or location.y is None:
                continue
            dist = math.hypot(location.x - player.x, location.y - player.y)
            if best_dist is None or dist < best_dist:
                best_dist = dist
                best = addr
        if best and best_dist is not None and best_dist > 250000.0:
            return 0
        return best

    def _find_spline_actor(self, spline_name: str, distance: float) -> int:
        player = self._player_location(self._possessed_pawn())
        best = 0
        best_dist = None
        for addr in self.train_actors:
            parsed = self._uobj(addr)
            if not parsed:
                continue
            props = self._class_props(parsed["class_ptr"])
            if "current_splineBP_actor_front" not in props:
                continue
            spline_actor = self.u64(addr + props["current_splineBP_actor_front"][0])
            spline_obj = self._uobj(spline_actor) if spline_actor else None
            if not spline_obj or spline_obj.get("name") != spline_name:
                continue
            sample = self._world_at_spline_distance(spline_actor, float(distance))
            if sample.x is None or sample.y is None:
                if best == 0:
                    best = spline_actor
                continue
            if player.x is None or player.y is None:
                return spline_actor
            dist = math.hypot(sample.x - player.x, sample.y - player.y)
            if best_dist is None or dist < best_dist:
                best_dist = dist
                best = spline_actor
        if best and best_dist is not None and best_dist > 500000.0:
            return 0
        return best

    def _vec3(self, addr: int) -> Vec3:
        data = self.read(addr, 24)
        if len(data) != 24:
            return Vec3()
        x, y, z = struct.unpack("<ddd", data)
        return Vec3(x=x, y=y, z=z)

    def _read_train_actor(self, pawn: int) -> TrainTelemetry:
        train = TrainTelemetry()
        parsed = self._uobj(pawn) if pawn else None
        if not parsed or parsed.get("class_name") not in TRAIN_CLASSES | WAGON_CLASSES:
            return train
        train.name = parsed["name"]
        train.class_name = parsed["class_name"]
        tprops = self._class_props(parsed["class_ptr"])
        raw_speed = self.f64(pawn + tprops["Speed"][0]) if "Speed" in tprops else None
        train.speed_cm_s = raw_speed
        for src, dest in TRAIN_SPEED_FIELDS.items():
            if src in tprops:
                setattr(train, dest, cm_s_to_km_h(self.f64(pawn + tprops[src][0])))
        if "Speedometer" in tprops:
            needle = self.f64(pawn + tprops["Speedometer"][0])
            train.speedometer_needle = needle
            train.speedometer = train.speed
        max_speed = self.f64(pawn + tprops["Max Speed"][0]) if "Max Speed" in tprops else None
        possessed = bool(self.u8(pawn + tprops["isPossess?"][0])) if "isPossess?" in tprops else False
        if max_speed:
            train.max_speed = cm_s_to_km_h(max_speed)
        elif possessed and "Pawn Max Speed" in tprops:
            train.max_speed = cm_s_to_km_h(self.f64(pawn + tprops["Pawn Max Speed"][0]))
        elif "AI Max Speed" in tprops and self.f64(pawn + tprops["AI Max Speed"][0]):
            train.max_speed = cm_s_to_km_h(self.f64(pawn + tprops["AI Max Speed"][0]))
        elif "Pawn Max Speed" in tprops:
            train.max_speed = cm_s_to_km_h(self.f64(pawn + tprops["Pawn Max Speed"][0]))
        else:
            train.max_speed = max_speed
        for src, dest in TRAIN_FLOATS.items():
            if src in tprops:
                setattr(train, dest, self.f64(pawn + tprops[src][0]))
        for src, dest in TRAIN_FLOATS32.items():
            if src in tprops:
                setattr(train, dest, self.f32(pawn + tprops[src][0]))
        if "desired_speed" in tprops:
            train.desired_speed = cm_s_to_km_h(self.f64(pawn + tprops["desired_speed"][0]))
        if "Positive Speed" in tprops:
            train.positive_speed = cm_s_to_km_h(self.f64(pawn + tprops["Positive Speed"][0]))
        for src, dest in TRAIN_BOOLS.items():
            if src in tprops:
                value = self.u8(pawn + tprops[src][0])
                setattr(train, dest, None if value is None else bool(value))
        left_geo = self._door_side_open(pawn, tprops, "doors_leve")
        right_geo = self._door_side_open(pawn, tprops, "doors_prave")
        if left_geo is not None:
            train.left_door_open = left_geo
        if right_geo is not None:
            train.right_door_open = right_geo
        if train.left_door_open is not None or train.right_door_open is not None:
            train.door_open = bool(train.left_door_open) or bool(train.right_door_open)
        for src, dest in TRAIN_INTS.items():
            if src in tprops:
                setattr(train, dest, self.i32(pawn + tprops[src][0]))
        if "headlight_state" in tprops:
            train.headlight_state = self.u8(pawn + tprops["headlight_state"][0])
        train.next_speed_limit = self._next_speed_limit(pawn, tprops)
        train.sound = self._train_sound(pawn, tprops)
        train.announcement = self._announcement(pawn, tprops)
        for dest, value in self._read_lights(pawn, tprops).items():
            if hasattr(train, dest):
                setattr(train, dest, value)
        for src, dest in TRAIN_NAMES.items():
            if src in tprops and getattr(train, dest) is None:
                setattr(train, dest, self._fname_value(pawn + tprops[src][0]))
        if "Destinace" in tprops:
            train.destination = self._ftext_value(pawn + tprops["Destinace"][0])
        if "Route Code" in tprops:
            train.route_code = self._ftext_value(pawn + tprops["Route Code"][0]) or self._fname_value(
                pawn + tprops["Route Code"][0]
            )
        if "train_location" in tprops:
            train.position = self._aligned_location(pawn, tprops)
        train.render_position, train.render_rotation = self._train_render_pose(pawn, tprops)
        world = self._train_world_position(pawn, tprops)
        if world.x is not None and world.y is not None:
            train.world_position = world
            mapped = world_to_lonlat(world.x, world.y)
            if mapped:
                train.map_lon, train.map_lat = mapped
        for rot_name in ("Move_Train_rotator", "edited_Train_rotator", "New Rotation"):
            if rot_name in tprops and tprops[rot_name][1] >= 24:
                train.rotation = self._vec3(pawn + tprops[rot_name][0])
                break
        spline_actor = 0
        if "current_splineBP_actor_front" in tprops:
            spline_actor = self.u64(pawn + tprops["current_splineBP_actor_front"][0])
        spline_obj = self._uobj(spline_actor) if spline_actor else None
        if spline_obj:
            train.spline_name = spline_obj["name"]
            train.spline_class = spline_obj["class_name"]
            self._front_spline_actor = spline_actor
            self._front_spline_name = train.spline_name
        if "current_splineBP_actor_back" in tprops:
            back_actor = self.u64(pawn + tprops["current_splineBP_actor_back"][0])
            back_obj = self._uobj(back_actor) if back_actor else None
            if back_obj:
                train.spline_back_name = back_obj["name"]
        train.consist_id = train.evc or train.name
        train.sequence_number = self._sequence_number(pawn, tprops)
        train.cabin_clock = self._cabin_clock(pawn, tprops)
        hud_passengers = None
        if "HUDtrain" in tprops:
            hud_passengers = self._hud_widget_text(self.u64(pawn + tprops["HUDtrain"][0]), "passengers")
        if hud_passengers and hud_passengers.isdigit():
            train.passengers = int(hud_passengers)
        hud_name = None
        if "HUDtrain" in tprops:
            hud = self.u64(pawn + tprops["HUDtrain"][0])
            hud_name = self._hud_station_name(hud)
        if train.station_id is None and hud_name and hud_name != "name":
            train.station_id = hud_name
        if "timetable" in tprops:
            table = self.u64(pawn + tprops["timetable"][0])
            if table:
                self.timetable_actor = table
        return train

    def _read_all_trains(self, possessed: int) -> list[TrainTelemetry]:
        trains: list[TrainTelemetry] = []
        seen: set[int] = set()
        for addr in self.train_actors:
            if addr in seen:
                continue
            seen.add(addr)
            parsed = self._uobj(addr)
            if not parsed or parsed.get("class_name") not in TRAIN_CLASSES:
                continue
            item = self._read_train_actor(addr)
            if item.class_name:
                if possessed and addr == possessed:
                    item.possessed = True
                trains.append(item)
        trains.sort(key=lambda item: (not bool(item.possessed), item.name or ""))
        return trains

    def _car_addresses(self, pawn: int) -> list[int]:
        parsed = self._uobj(pawn) if pawn else None
        props = self._class_props(parsed["class_ptr"]) if parsed else {}
        key = "Vagons" if "Vagons" in props else "parent_Vagons" if "parent_Vagons" in props else None
        raw = self.read(pawn + props[key][0], 16) if key else b""
        ptr, num = struct.unpack_from("<Qi", raw) if len(raw) == 16 else (0, 0)
        data = self.read(ptr, num * 8) if ptr and 0 < num <= 16 else b""
        return [addr for (addr,) in struct.iter_unpack("<Q", data)] if len(data) == num * 8 else []

    def car_poses(self, pawn: int) -> tuple[float | None, list[tuple[str, Vec3, Vec3]]]:
        """The clock of the game and the places of the cars, nothing else, so it takes only a moment."""
        for _ in range(3):
            game_s, poses = self._game_seconds(pawn), []
            for addr in self._car_addresses(pawn):
                item = self._uobj(addr) if addr else None
                if item:
                    poses.append((item["name"], *self._car_pose(addr, self._class_props(item["class_ptr"]))))
            if self._game_seconds(pawn) == game_s:  # no new frame has begun meanwhile
                break
        return game_s, poses

    def _car_pose(self, addr: int, props: dict[str, tuple[int, int]]) -> tuple[Vec3, Vec3]:
        position, rotation = self._train_render_pose(addr, props)
        if "Back Whell Distance" in props:
            position, rotation = body_on_track(*self._bogies(addr, props), position, rotation, BODY_ABOVE_TRACK_CM)
        return position, rotation

    def _game_seconds(self, actor: int) -> float | None:
        """``TimeSeconds`` of the world the actor is in. The place in it is found by its running."""
        level = self.u64(actor + OUTER_OFFSET)
        world = self.u64(level + OUTER_OFFSET) if level else 0
        if not world:
            return None
        if self._world_time_offset is not None:
            value = self.f64(world + self._world_time_offset)
            return value if value is not None and 0 < value < 1e7 else None
        now = time.monotonic()
        first = self._world_before
        if first is None or first[0] != world or not 0 <= now - first[1] < 5:
            self._world_before = (world, now, self.read(world, WORLD_BYTES))
        elif now - first[1] > 1:
            self._world_time_offset = world_time_offset(first[2], self.read(world, WORLD_BYTES), now - first[1])
            self._world_before = None
        return None

    def _read_consist(self, pawn: int, possessed_actor: int = 0) -> list[ConsistVehicle]:
        parsed = self._uobj(pawn) if pawn else None
        if not parsed:
            return []
        tprops = self._class_props(parsed["class_ptr"])
        key = "Vagons" if "Vagons" in tprops else "parent_Vagons" if "parent_Vagons" in tprops else None
        if key is None:
            return []
        raw = self.read(pawn + tprops[key][0], 16)
        if len(raw) != 16:
            return []
        ptr, num, _maximum = struct.unpack("<Qii", raw)
        if not ptr or num <= 0 or num > 16:
            return []
        addresses = self.read(ptr, num * 8)
        if len(addresses) != num * 8:
            return []
        vehicles: list[ConsistVehicle] = []
        offsets: list[float | None] = []
        possessed_index: int | None = None
        for (addr,) in struct.iter_unpack("<Q", addresses):
            item = self._uobj(addr) if addr else None
            if not item:
                continue
            vehicle = ConsistVehicle(name=item["name"], class_name=item["class_name"])
            props = self._class_props(item["class_ptr"])
            vehicle.render_position, vehicle.render_rotation = self._car_pose(addr, props)
            if "train_location" in props:
                vehicle.position = self._aligned_location(addr, props)
            vehicle.world_position = self._train_world_position(addr, props)
            center = car_center(vehicle.world_position, vehicle.render_position)
            vehicle.map_lon, vehicle.map_lat = world_to_lonlat(center.x, center.y) or (None, None)
            for rotation_name in ("Move_Train_rotator", "edited_Train_rotator", "New Rotation"):
                if rotation_name in props and props[rotation_name][1] >= 24:
                    vehicle.rotation = self._vec3(addr + props[rotation_name][0])
                    break
            vehicle.left_door_open = self._door_side_open(addr, props, "doors_leve")
            vehicle.right_door_open = self._door_side_open(addr, props, "doors_prave")
            vehicle.open_doors = self._swing_doors_open(addr, props)
            if "Destinace" in props:
                vehicle.destination = self._ftext_value(addr + props["Destinace"][0])
            if "Poradove_cislo" in props:
                sign = self.u64(addr + props["Poradove_cislo"][0])
                sign_object = self._uobj(sign) if sign else None
                if sign_object and sign_object["class_name"] == "TextRenderComponent":
                    sign_props = self._class_props(sign_object["class_ptr"])
                    if "Text" in sign_props:
                        vehicle.route_code = self._ftext_value(sign + sign_props["Text"][0])
            for property_name, field in (("isHeadLight_ON?", "headlights_on"), ("saloon_light_ON?", "saloon_light_on")):
                if property_name in props:
                    enabled = self.u8(addr + props[property_name][0])
                    if enabled is not None:
                        setattr(vehicle, field, bool(enabled))
            for field, value in self._read_lights(addr, props).items():
                setattr(vehicle, field, value)
            if "Vevc Given" in props:
                number = self.i32(addr + props["Vevc Given"][0]) if props["Vevc Given"][1] == 4 else self._fname_value(
                    addr + props["Vevc Given"][0])
                vehicle.vehicle_number = str(number) if number else None
            if vehicle.left_door_open is None and "IsLeftDoorOpen?" in props:
                raw_left = self.u8(addr + props["IsLeftDoorOpen?"][0])
                vehicle.left_door_open = None if raw_left is None else bool(raw_left)
            if vehicle.right_door_open is None and "IsRightDoorOpen?" in props:
                raw_right = self.u8(addr + props["IsRightDoorOpen?"][0])
                vehicle.right_door_open = None if raw_right is None else bool(raw_right)
            raw_possessed = self.u8(addr + props["isPossess?"][0]) if "isPossess?" in props else None
            if raw_possessed is not None:
                vehicle.possessed = bool(raw_possessed)
            if possessed_actor and addr == possessed_actor:
                possessed_index = len(vehicles)
            vehicles.append(vehicle)
            offset = props.get("CalibrationDistanceToLoco")
            offsets.append(self.f64(addr + offset[0]) if offset and offset[1] == 8 else None)
        if possessed_index is not None:
            for index, vehicle in enumerate(vehicles):
                vehicle.possessed = index == possessed_index
        return annotate_consist(order_consist(vehicles, offsets))

    def _hud_widget_text(self, hud: int, key: str) -> str | None:
        parsed = self._uobj(hud) if hud else None
        if not parsed:
            return None
        props = self._class_props(parsed["class_ptr"])
        if key not in props:
            return None
        widget = self.u64(hud + props[key][0])
        widget_obj = self._uobj(widget) if widget else None
        if not widget_obj:
            return None
        wprops = self._class_props(widget_obj["class_ptr"])
        if "Text" not in wprops:
            return None
        return self._ftext_value(widget + wprops["Text"][0])

    def _read_hud(self, pawn: int) -> HudTelemetry:
        hud = HudTelemetry()
        parsed = self._uobj(pawn) if pawn else None
        if not parsed:
            return hud
        tprops = self._class_props(parsed["class_ptr"])
        if "HUDtrain" not in tprops:
            return hud
        widget = self.u64(pawn + tprops["HUDtrain"][0])
        hud.speed_text = self._hud_widget_text(widget, "Speed")
        hud.limit_text = self._hud_widget_text(widget, "Limit")
        hud.station_text = self._hud_widget_text(widget, "stanice_name")
        hud.passengers_text = self._hud_widget_text(widget, "passengers")
        hud.ars_text = self._hud_widget_text(widget, "ars_text")
        return hud

    def _wagon_positions(self, actor: int, props: dict[str, tuple[int, int]]) -> list[Vec3]:
        key = "Vagons" if "Vagons" in props else "parent_Vagons" if "parent_Vagons" in props else None
        if key is None:
            return []
        raw = self.read(actor + props[key][0], 16)
        if len(raw) != 16:
            return []
        ptr, num, _maximum = struct.unpack("<Qii", raw)
        if not ptr or num <= 0 or num > 16:
            return []
        positions: list[Vec3] = []
        for index in range(num):
            addr = self.u64(ptr + index * 8)
            item = self._uobj(addr) if addr else None
            if not item or item.get("class_name") not in WAGON_CLASSES:
                continue
            wprops = self._class_props(item["class_ptr"])
            if "train_location" in wprops:
                positions.append(self._vec3(addr + wprops["train_location"][0]))
        return positions

    def _spline_geom(self, actor: int) -> dict[str, Any] | None:
        parsed = self._uobj(actor) if actor else None
        cached = self.spline_cache.get(actor)
        # Another loaded map has other tracks at the same addresses.
        if cached and parsed and cached["track"] == (parsed["outer"], parsed["name"]):
            return cached
        if not parsed:
            self.spline_cache.pop(actor, None)
            return None
        props = self._class_props(parsed["class_ptr"])
        if "RootComponent" not in props or "Spline" not in props:
            return None
        root = self.u64(actor + props["RootComponent"][0])
        spline = self.u64(actor + props["Spline"][0])
        root_obj = self._uobj(root) if root else None
        spline_obj = self._uobj(spline) if spline else None
        if not root_obj or not spline_obj:
            return None
        rprops = self._class_props(root_obj["class_ptr"])
        sprops = self._class_props(spline_obj["class_ptr"])
        if "RelativeLocation" not in rprops or "RelativeRotation" not in rprops or "SplineCurves" not in sprops:
            return None
        loc = self._vec3(root + rprops["RelativeLocation"][0])
        rot = self._vec3(root + rprops["RelativeRotation"][0])
        off, size = sprops["SplineCurves"]
        curves = self.read(spline + off, size)
        if len(curves) < 16:
            return None
        ptr, num, _maximum = struct.unpack_from("<Qii", curves, 0)
        keys: list[SplineKey] = []
        if ptr and 0 < num < 800:
            for index in range(num):
                chunk = self.read(ptr + index * 88, 88)
                if len(chunk) < 88:
                    break
                keys.append((
                    struct.unpack_from("<ddd", chunk, 8), struct.unpack_from("<ddd", chunk, 32),
                    struct.unpack_from("<ddd", chunk, 56), chunk[80],
                ))
        points = [key[0] for key in keys]
        if len(points) < 2 or loc.x is None or loc.y is None or rot.y is None:
            return None
        max_abs = max(max(abs(pt[0]), abs(pt[1])) for pt in points)
        use_local = not (math.hypot(loc.x, loc.y) < 1000 and max_abs > 50000)
        # Some tracks are placed mirrored: with a negative scale.
        scale = self._vec3(root + rprops["RelativeScale3D"][0]) if "RelativeScale3D" in rprops else Vec3()
        curve = [tuple(value * (factor or 1.0) for value, factor in zip(point, (scale.x, scale.y, scale.z)))
                 for point in spline_curve(keys)]
        distances = [0.0]
        for start, end in zip(curve, curve[1:]):
            distances.append(distances[-1] + math.dist(start, end))
        table: list[tuple[float, float]] = []
        if len(curves) >= 88 and not curves[16]:  # not a loop
            # SplineCurves: position, rotation and scale curves of 24 bytes each, then the table.
            row_ptr, rows, _maximum = struct.unpack_from("<Qii", curves, 72)
            if row_ptr and 1 < rows < 20000:
                data = self.read(row_ptr, rows * 20)
                if len(data) == rows * 20:
                    table = [struct.unpack_from("<ff", data, index * 20) for index in range(rows)]
        geom = {
            "track": (parsed["outer"], parsed["name"]),
            "keys": keys,
            "table": table if sound_table(table, len(keys)) else [],
            "scale": (scale.x or 1.0, scale.y or 1.0, scale.z or 1.0),
            "points": curve,
            "distances": distances,
            "root": loc,
            "yaw": rot.y,
            "use_local": use_local,
        }
        self.spline_cache[actor] = geom
        return geom

    def _world_at_spline_distance(self, spline_actor: int, distance: float) -> Vec3:
        geom = self._spline_geom(spline_actor) if spline_actor else None
        if not geom:
            return Vec3()
        if geom["table"]:
            point = point_by_table(geom["keys"], geom["table"], float(distance or 0.0))
            lx, ly, lz = (value * factor for value, factor in zip(point, geom["scale"]))
        else:
            lx, ly, lz = point_on_curve(geom["points"], geom["distances"], float(distance or 0.0))
        if geom["use_local"]:
            yaw = math.radians(float(geom["yaw"]))
            root = geom["root"]
            wx = float(root.x) + lx * math.cos(yaw) - ly * math.sin(yaw)
            wy = float(root.y) + lx * math.sin(yaw) + ly * math.cos(yaw)
            wz = float(root.z or 0.0) + lz
            return Vec3(x=wx, y=wy, z=wz)
        return Vec3(x=lx, y=ly, z=lz)

    def _world_on_spline(self, spline_name: str | None, distance: float | None) -> Vec3:
        if not spline_name or distance is None:
            return Vec3()
        try:
            if (
                self.handle
                and self._front_spline_actor
                and self._front_spline_name == spline_name
                and self._uobj(self._front_spline_actor)
            ):
                cached = self._world_at_spline_distance(self._front_spline_actor, float(distance))
                player = self._player_location(self._possessed_pawn())
                if (
                    cached.x is not None
                    and cached.y is not None
                    and (
                        player.x is None
                        or player.y is None
                        or math.hypot(cached.x - player.x, cached.y - player.y) <= 500000.0
                    )
                ):
                    return cached
            self._ensure_attached()
        except Exception:
            self.close()
            return Vec3()
        if not self.handle:
            return Vec3()
        try:
            self._refresh_names_if_needed()
            self._ensure_objects()
            spline_actor = self._find_spline_actor(spline_name, float(distance))
            spline_obj = self._uobj(spline_actor) if spline_actor else None
            if not spline_obj:
                return Vec3()
            self._front_spline_actor = spline_actor
            self._front_spline_name = spline_obj.get("name")
            return self._world_at_spline_distance(spline_actor, float(distance))
        except Exception:
            self.close()
            return Vec3()

    def _train_world_position(self, actor: int, props: dict[str, tuple[int, int]]) -> Vec3:
        if "current_splineBP_actor_front" not in props:
            return Vec3()
        spline_actor = self.u64(actor + props["current_splineBP_actor_front"][0])
        distance = None
        if "Front Whell Distance" in props:
            distance = self.f64(actor + props["Front Whell Distance"][0])
        if distance is None and "Distance Detect Front" in props:
            distance = self.f32(actor + props["Distance Detect Front"][0])
        return self._world_at_spline_distance(spline_actor, float(distance or 0.0))

    def _bogies(self, actor: int, props: dict[str, tuple[int, int]]) -> tuple[Vec3, Vec3]:
        """Both bogies on the track. Their distances are read at once, so they belong to one moment."""
        front, back = props.get("Front Whell Distance"), props.get("Back Whell Distance")
        splines = [props.get(f"current_splineBP_actor_{end}") for end in ("front", "back")]
        if not front or not back or not all(splines) or front[1] != 8 or back[1] != 8:
            return Vec3(), Vec3()
        start = min(front[0], back[0])
        data = self.read(actor + start, abs(front[0] - back[0]) + 8)
        if len(data) != abs(front[0] - back[0]) + 8:
            return Vec3(), Vec3()
        distances = [struct.unpack_from("<d", data, item[0] - start)[0] for item in (front, back)]
        points = [self._world_at_spline_distance(self.u64(actor + spline[0]), distance)
                  for spline, distance in zip(splines, distances)]
        return points[0], points[1]

    def _actor_array(self, addr: int) -> list[int]:
        raw = self.read(addr, 16)
        if len(raw) != 16:
            return []
        ptr, num, _maximum = struct.unpack("<Qii", raw)
        if not ptr or num <= 0 or num > 32:
            return []
        return [self.u64(ptr + index * 8) for index in range(num)]

    def _component_location(self, component: int) -> tuple[float, float, float] | None:
        parsed = self._uobj(component) if component else None
        if not parsed:
            return None
        props = self._class_props(parsed["class_ptr"])
        if "RelativeLocation" not in props:
            return None
        loc = self._vec3(component + props["RelativeLocation"][0])
        if loc.x is None or loc.y is None or loc.z is None:
            return None
        return (loc.x, loc.y, loc.z)

    def _door_leaves_open(self, door: int) -> bool | None:
        parsed = self._uobj(door) if door else None
        if not parsed:
            return None
        props = self._class_props(parsed["class_ptr"])
        direction = next((key for key in props if key.startswith("Door_Timeline__Direction_")), None)
        closing = None if direction is None else self.u8(door + props[direction][0]) != 0
        moved = False
        checked = False
        for leaf_name, default_name in (
            ("DoorLeft", "doorLeft_default_loc"),
            ("DoorRight", "doorRight_default_loc"),
        ):
            if leaf_name not in props or default_name not in props and direction is None:
                continue
            leaf = self.u64(door + props[leaf_name][0])
            current = self._component_location(leaf)
            # The doors that tell the direction do not tell the closed place, it is their origin.
            default = self._vec3(door + props[default_name][0]) if default_name in props else Vec3(0.0, 0.0, 0.0)
            if current is None or default.x is None or default.y is None or default.z is None:
                continue
            checked = True
            delta = math.dist(current, (default.x, default.y, default.z))
            # They start slowly: only the direction of the slide tells an opening door from
            # a closing one, and right from its first move.
            if delta > (8.0 if closing is None else 0.05) and not closing:
                moved = True
        if not checked:
            return None
        return moved

    def _door_side_open(self, actor: int, props: dict[str, tuple[int, int]], key: str) -> bool | None:
        if key not in props:
            return None
        opened = False
        checked = False
        for door in self._actor_array(actor + props[key][0]):
            state = self._door_leaves_open(door)
            if state is None:
                continue
            checked = True
            opened = opened or state
        if not checked:
            return None
        return opened

    def _swing_doors_open(self, actor: int, props: dict[str, tuple[int, int]]) -> list[str] | None:
        """Names of the hand-operated doors that are open or just opening."""
        opened: list[str] = []
        known = False
        for component_name, (name, closed_yaw) in SWING_DOOR_COMPONENTS.items():
            component = self.u64(actor + props[component_name][0]) if component_name in props else None
            parsed = self._uobj(component) if component else None
            child_props = self._class_props(parsed["class_ptr"]) if parsed else {}
            door = self.u64(component + child_props["ChildActor"][0]) if "ChildActor" in child_props else None
            parsed = self._uobj(door) if door else None
            if not parsed:
                continue
            door_props = self._class_props(parsed["class_ptr"])
            direction = next((key for key in door_props if key.startswith("Timeline__Direction_")), None)
            # The destination board of the 81-71 has the place of a door, but no hinge.
            if direction is None or "door_front_driver" not in door_props:
                continue
            leaf = self.u64(door + door_props["door_front_driver"][0])
            parsed = self._uobj(leaf) if leaf else None
            leaf_props = self._class_props(parsed["class_ptr"]) if parsed else {}
            yaw = self._vec3(leaf + leaf_props["RelativeRotation"][0]).y if "RelativeRotation" in leaf_props else None
            if yaw is None:
                continue
            known = True
            # "Door Is Open" changes only when the swing ends, a second late.
            moved = abs((yaw - closed_yaw + 180) % 360 - 180) > 0.5
            if moved and self.u8(door + door_props[direction][0]) == 0:
                opened.append(name)
        return opened if known else None

    def _aligned_location(self, actor: int, props: dict[str, tuple[int, int]]) -> Vec3:
        location = self._vec3(actor + props["train_location"][0])
        parsed = self._uobj(actor)
        if not parsed or parsed.get("class_name") not in TRAIN_CLASSES:
            return location
        return align_consist_position(location, self._wagon_positions(actor, props))

    def _sequence_number(self, pawn: int, tprops: dict[str, tuple[int, int]]) -> str | None:
        if "Poradove_cislo" not in tprops:
            return None
        component = self.u64(pawn + tprops["Poradove_cislo"][0])
        parsed = self._uobj(component) if component else None
        if not parsed:
            return None
        props = self._class_props(parsed["class_ptr"])
        if "Text" not in props:
            return None
        return self._ftext_value(component + props["Text"][0])

    def _cabin_clock(self, pawn: int, tprops: dict[str, tuple[int, int]]) -> str | None:
        if "BP_LCDClock_edit" not in tprops:
            return None
        child = self.u64(pawn + tprops["BP_LCDClock_edit"][0])
        child_obj = self._uobj(child) if child else None
        if not child_obj:
            return None
        cprops = self._class_props(child_obj["class_ptr"])
        if "ChildActor" not in cprops:
            return None
        actor = self.u64(child + cprops["ChildActor"][0])
        actor_obj = self._uobj(actor) if actor else None
        if not actor_obj:
            return None
        aprops = self._class_props(actor_obj["class_ptr"])
        needed = ("CustomTimeCacheHour", "CustomTimeCacheMinute", "CustomTimeCacheSecond")
        if not all(name in aprops for name in needed):
            return None
        hour = self.i32(actor + aprops["CustomTimeCacheHour"][0])
        minute = self.i32(actor + aprops["CustomTimeCacheMinute"][0])
        second = self.i32(actor + aprops["CustomTimeCacheSecond"][0])
        if hour is None or minute is None or second is None:
            return None
        if not (0 <= hour <= 23 and 0 <= minute <= 59 and 0 <= second <= 59):
            return None
        return f"{hour:02d}:{minute:02d}:{second:02d}"

    def _hud_station_name(self, hud: int) -> str | None:
        parsed = self._uobj(hud) if hud else None
        if not parsed:
            return None
        props = self._class_props(parsed["class_ptr"])
        if "stanice_name" not in props:
            return None
        widget = self.u64(hud + props["stanice_name"][0])
        widget_obj = self._uobj(widget) if widget else None
        if not widget_obj:
            return None
        wprops = self._class_props(widget_obj["class_ptr"])
        if "Text" not in wprops:
            return None
        return self._ftext_value(widget + wprops["Text"][0])

    def _read_clock(self) -> ClockTelemetry:
        clock = ClockTelemetry()
        parsed = self._uobj(self.clock_actor) if self.clock_actor else None
        if not parsed:
            return clock
        props = self._class_props(parsed["class_ptr"])
        if "Current Time" in props:
            ticks_data = self.read(self.clock_actor + props["Current Time"][0], 8)
            if len(ticks_data) == 8:
                clock.current_time = format_timespan(struct.unpack("<q", ticks_data)[0])
        if "isMetroOpen?" in props:
            value = self.u8(self.clock_actor + props["isMetroOpen?"][0])
            clock.metro_open = None if value is None else bool(value)
        return clock

    def _read_timetable(self, train: TrainTelemetry) -> TimetableTelemetry:
        table = TimetableTelemetry()
        parsed = self._uobj(self.timetable_actor) if self.timetable_actor else None
        if not parsed or parsed.get("class_name") != "timetable_C":
            if train.station_id:
                table.station_name = train.station_id
            return table
        props = self._class_props(parsed["class_ptr"])
        addr = parsed["addr"]
        if "stanice_name" in props:
            table.station_name = self._fname_value(addr + props["stanice_name"][0])
        if "starting_station" in props:
            table.starting_station = self._fname_value(addr + props["starting_station"][0])
        if "konecna_current" in props:
            table.terminal_current = self._fname_value(addr + props["konecna_current"][0])
        if "smer1" in props:
            value = self.u8(addr + props["smer1"][0])
            table.direction_smer1 = None if value is None else bool(value)
        if "Body" in props:
            table.delay_score = self.f64(addr + props["Body"][0])
        for src, dest in (("prijezd_time", "arrival_time"), ("odjezd_time", "departure_time")):
            if src in props:
                data = self.read(addr + props[src][0], 8)
                if len(data) == 8:
                    setattr(table, dest, format_timespan(struct.unpack("<q", data)[0]))
        return table


# Component of the vehicle: (name of the door, yaw of its closed leaf).
SWING_DOOR_COMPONENTS = {
    "BP_Door_Inner": ("driver", 0.0),
    "door_front_front_BP1": ("front", 0.0),
    "door_back_vagon_BP2": ("back", 180.0),
    "door_back_vagon_BP3": ("back_2", 180.0),
    "door_interior": ("cab", 0.0),
}


class LiveSource:
    def __init__(self) -> None:
        self._reader = LiveReader()

    def read(self) -> TelemetrySnapshot:
        from .nickname import attach_player_name

        return attach_player_name(self._reader.snapshot())

    def read_train(self, address: int) -> TelemetrySnapshot:
        return self._reader.snapshot_for_train(address)

    def car_poses(self, address: int) -> tuple[float | None, list[tuple[str, Vec3, Vec3]]]:
        return self._reader.car_poses(address)

    def world_on_spline(self, spline_name: str | None, distance: float | None) -> Vec3:
        return self._reader.world_on_spline(spline_name, distance)

    def close(self) -> None:
        self._reader.close()
