import math
import struct

from bis_telemetry.live import (
    FNAME_POOL_RVA,
    align_consist_position,
    annotate_consist,
    body_on_track,
    order_consist,
    car_center,
    decode_fname_entry,
    format_timespan,
    LiveReader,
    point_by_table,
    point_on_curve,
    sound_table,
    spline_curve,
    usable_text,
)
from bis_telemetry.model import ConsistVehicle
from bis_telemetry.model import Vec3, cm_s_to_km_h


def test_decode_ascii_fname() -> None:
    payload = bytes([0x00, 0x01]) + b"None"
    decoded = decode_fname_entry(payload, 0)
    assert decoded is not None
    name, consumed = decoded
    assert name == "None"
    assert consumed == 6


def test_new_names_are_added_without_reading_the_whole_pool_again() -> None:
    def entry(name: str) -> bytes:
        data = struct.pack("<H", len(name) << 6) + name.encode()
        return data + bytes(len(data) % 2)

    class Pool(LiveReader):
        def __init__(self) -> None:
            self.base, self.props_cache = 0, {}
            self.blocks = [bytearray(entry("None") + entry("Train"))]
            self.read_bytes = 0

        def read(self, addr: int, size: int) -> bytes:
            if addr == FNAME_POOL_RVA:
                return struct.pack("<II", len(self.blocks) - 1, len(self.blocks[-1]))
            if addr == FNAME_POOL_RVA + 8:
                return b"".join(struct.pack("<Q", 0x1000000 * (index + 1)) for index in range(len(self.blocks)))
            block, offset = divmod(addr, 0x1000000)
            data = bytes(self.blocks[block - 1][offset:offset + size])
            self.read_bytes += len(data)
            return data

    pool = Pool()
    pool._load_fnames()
    assert pool.fnames == {0: "None", 3: "Train"}
    pool.blocks[0] += b"".join(entry(f"Old_{number}") for number in range(5000))
    pool._refresh_names_if_needed()
    pool.props_cache[1] = {}
    pool.read_bytes = 0
    pool._refresh_names_if_needed()
    assert pool.read_bytes == 0 and pool.props_cache  # nothing new, nothing read
    pool.blocks[0] += entry("Wagon")
    pool._refresh_names_if_needed()
    assert pool.read_bytes == len(entry("Wagon")) and not pool.props_cache
    assert pool.fnames[pool.name_to_index["Wagon"]] == "Wagon"
    # An entry the game has made room for and not written yet.
    at = len(pool.blocks[0])
    pool.blocks[0] += bytes(len(entry("Signal")))
    pool._refresh_names_if_needed()
    pool.blocks[0][at:] = entry("Signal")
    pool.blocks[0] += bytes(0x20000 - len(pool.blocks[0]))
    pool.blocks.append(bytearray(entry("Next") + entry("Last")))
    pool._refresh_names_if_needed()
    assert pool.fnames[at >> 1] == "Signal"
    assert pool.fnames[1 << 16] == "Next" and pool.fnames[(1 << 16) + 3] == "Last"
    known = dict(pool.fnames)
    pool._load_fnames()
    assert pool.fnames == known


def test_format_timespan() -> None:
    ticks = ((23 * 3600) + (18 * 60) + 38) * 10_000_000
    assert format_timespan(ticks) == "23:18:38"


def test_speed_conversion_matches_hud_scale() -> None:
    assert round(cm_s_to_km_h(300.82773577673447) or 0.0, 1) == 10.8
    assert cm_s_to_km_h(0.0) == 0.0
    assert round(cm_s_to_km_h(1600.0) or 0.0, 1) == 57.6
    assert int(cm_s_to_km_h(300.82773577673447) or 0.0) == 10


def test_align_rear_cab_to_wagons() -> None:
    wagons = [Vec3(x=78197.8, y=44683.1, z=-696.7), Vec3(x=79602.5, y=42737.8, z=-696.7)]
    rear = Vec3(x=-80999.6, y=-40791.0, z=-696.7)
    aligned = align_consist_position(rear, wagons)
    assert aligned.x == 80999.6
    assert aligned.y == 40791.0
    front = Vec3(x=76806.2, y=46625.4, z=-696.7)
    assert align_consist_position(front, wagons) == front


def test_consist_marks_8171_cabs_and_wagons() -> None:
    ordered = annotate_consist(
        [
            ConsistVehicle(name="rear", class_name="BP_Train_8171_C", position=Vec3(x=60, y=0)),
            ConsistVehicle(name="mid", class_name="BP_Train_8171_vagon_C", position=Vec3(x=20, y=0)),
            ConsistVehicle(
                name="front",
                class_name="BP_Train_8171_C",
                possessed=True,
                position=Vec3(x=0, y=0),
            ),
        ]
    )
    assert [item.role for item in ordered] == ["cab", "wagon", "cab"]
    assert ordered[0].name == "front"
    assert ordered[0].train_type == "81-71"


def test_consist_preserves_mixed_vehicle_classes_and_roles() -> None:
    vehicles = annotate_consist(
        [
            ConsistVehicle(name="front", class_name="BP_Train_8171_C", possessed=True),
            ConsistVehicle(name="inserted_8172", class_name="BP_Train_8172_C"),
            ConsistVehicle(name="inserted_wagon", class_name="BP_Train_8171_vagon_C"),
            ConsistVehicle(
                name="inserted_master",
                class_name="BP_Train_Master_TM_NewOVRDRW_V2_C",
            ),
        ]
    )
    assert [item.class_name for item in vehicles] == [
        "BP_Train_8171_C",
        "BP_Train_8172_C",
        "BP_Train_8171_vagon_C",
        "BP_Train_Master_TM_NewOVRDRW_V2_C",
    ]
    assert [item.role for item in vehicles] == ["cab", "cab", "wagon", "cab"]


def test_consist_order_does_not_flip_when_world_axis_changes() -> None:
    cars = [
        ConsistVehicle(name="front", class_name="BP_Train_8171_C", possessed=True),
        ConsistVehicle(name="middle", class_name="BP_Train_8171_vagon_C"),
        ConsistVehicle(name="rear", class_name="BP_Train_8171_C"),
    ]
    names_by_axis = []
    for positions in (
        (Vec3(x=0, y=0), Vec3(x=100, y=0), Vec3(x=200, y=0)),
        (Vec3(x=0, y=0), Vec3(x=0, y=200), Vec3(x=0, y=100)),
    ):
        for car, position in zip(cars, positions):
            car.position = position
        names_by_axis.append([item.name for item in annotate_consist(cars.copy())])

    assert names_by_axis == [["front", "middle", "rear"], ["front", "middle", "rear"]]


def test_consist_follows_the_cars_along_the_track() -> None:
    # The game keeps this train as middle, front, rear; the map drew the
    # front car and the middle one over each other and the driver in the second.
    def cars() -> list[ConsistVehicle]:
        return [
            ConsistVehicle(name="middle", class_name="BP_Train_8171_vagon_C"),
            ConsistVehicle(name="front", class_name="BP_Train_8171_C", possessed=True),
            ConsistVehicle(name="rear", class_name="BP_Train_8171_C"),
        ]

    for offsets in ([-2050.0, 0.0, -4100.0], [2050.0, 0.0, 4100.0]):
        ordered = annotate_consist(order_consist(cars(), offsets))
        assert [item.name for item in ordered] == ["front", "middle", "rear"]
        assert [item.role for item in ordered] == ["cab", "wagon", "cab"]
    # Without usable distances the order of the game stays.
    for offsets in ([None, 0.0, -4100.0], [0.0, 0.0, 0.0], [math.nan, 0.0, 1.0]):
        assert [item.name for item in order_consist(cars(), offsets)] == ["middle", "front", "rear"]


def test_consist_reads_the_distances_of_the_cars() -> None:
    names = {1000: "middle", 2000: "front", 3000: "rear"}

    class Reader:
        _read_consist = LiveReader._read_consist
        _car_pose = LiveReader._car_pose

        def _uobj(self, address):
            if address == 900:
                return {"name": "pawn", "class_name": "BP_Train_8171_C", "class_ptr": 1}
            return {"name": names[address], "class_name": "BP_Train_8171_C", "class_ptr": 2}

        def _class_props(self, class_ptr):
            return {"Vagons": (0x10, 16)} if class_ptr == 1 else {"CalibrationDistanceToLoco": (0x20, 8)}

        def read(self, address, length):
            return struct.pack("<Qii", 5000, 3, 3) if address == 916 else struct.pack("<QQQ", *names)

        def f64(self, address):
            return {1032: -2050.0, 2032: 0.0, 3032: -4100.0}[address]

        def _train_world_position(self, _address, _props):
            return Vec3()

        def _train_render_pose(self, _address, _props):
            return Vec3(), Vec3()

        def _door_side_open(self, _address, _props, _side):
            return None

        def _swing_doors_open(self, _address, _props):
            return None

        def _read_lights(self, _address, _props):
            return {}

    cars = Reader()._read_consist(900, possessed_actor=2000)
    assert [(car.name, car.possessed) for car in cars] == [("front", True), ("middle", False), ("rear", False)]


def test_consist_highlight_uses_possession_flag_not_duplicate_actor_name() -> None:
    class Reader:
        _read_consist = LiveReader._read_consist
        _car_pose = LiveReader._car_pose
        _read_lights = LiveReader._read_lights
        _component_state = LiveReader._component_state
        possession_flags = {}

        def _uobj(self, address: int):
            return {
                900: {"name": "CAB", "class_name": "BP_Train_8171_C", "class_ptr": 1},
                1000: {"name": "CAB", "class_name": "BP_Train_8171_C", "class_ptr": 2},
                1010: {"name": "CAB", "class_name": "BP_Train_8171_C", "class_ptr": 3},
                1020: {"name": "WAGON", "class_name": "BP_Train_8171_vagon_C", "class_ptr": 4},
            }.get(address)

        def _class_props(self, class_ptr: int):
            if class_ptr == 1:
                return {"Vagons": (0x10, 16)}
            return {"isPossess?": (0x08, 1)}

        def read(self, address: int, length: int) -> bytes:
            if address == 916 and length == 16:
                return struct.pack("<Qii", 5000, 3, 3)
            if address == 5000 and length == 24:
                return struct.pack("<QQQ", 1000, 1010, 1020)
            return b""

        def u8(self, address: int) -> int | None:
            return self.possession_flags.get(address, 0)

        def _train_world_position(self, _address: int, _props):
            return Vec3()

        def _train_render_pose(self, _address: int, _props):
            return Vec3(), Vec3()

        def _door_side_open(self, _address: int, _props, _side: str):
            return None

        def _swing_doors_open(self, _address: int, _props):
            return None

    reader = Reader()
    reader.possession_flags = {1008: 1, 1018: 0, 1028: 0}
    by_actor = LiveReader._read_consist(reader, 900, possessed_actor=1010)
    reader.possession_flags = {1008: 0, 1018: 1, 1028: 0}
    by_flag = LiveReader._read_consist(reader, 900)

    assert [vehicle.name for vehicle in by_actor] == ["CAB", "CAB", "WAGON"]
    assert [vehicle.possessed for vehicle in by_actor] == [False, True, False]
    assert [vehicle.possessed for vehicle in by_flag] == [False, True, False]


def test_hand_operated_doors_are_open_from_the_start_of_the_swing() -> None:
    class Reader:
        # yaw of the leaf and direction of the swing (0 opens, 1 closes)
        doors = {"BP_Door_Inner": (0.0, 0), "door_front_front_BP1": (-3.0, 0), "door_back_vagon_BP2": (101.0, 0),
                 "door_back_vagon_BP3": (-180.0, 1), "door_interior": (60.0, 1)}
        names = list(doors)

        def u64(self, address):
            return address + 0x1000

        def u8(self, address):
            return self.doors[self.names[(address & 0xFFF) // 16]][1]

        def _uobj(self, address):
            return {"class_ptr": address >> 12}

        def _class_props(self, level):
            return {1: {"ChildActor": (0, 8)}, 2: {"door_front_driver": (0, 8), "Timeline__Direction_0F28AC": (0, 1)},
                    3: {"RelativeRotation": (0, 24)}}[level]

        def _vec3(self, address):
            return Vec3(0.0, self.doors[self.names[(address & 0xFFF) // 16]][0], 0.0)

    props = {name: (index * 16, 8) for index, name in enumerate(Reader.names)}
    assert LiveReader._swing_doors_open(Reader(), 0, props) == ["front", "back"]
    assert LiveReader._swing_doors_open(Reader(), 0, {}) is None


def test_passenger_doors_are_open_from_the_first_move_of_the_slide() -> None:
    class Door:
        def __init__(self, shift: float, direction: int | None) -> None:
            self.shift, self.direction = shift, direction

        def _uobj(self, _address):
            return {"class_ptr": 1}

        def _class_props(self, _class_ptr):
            if self.direction is None:
                return {"DoorLeft": (0, 8), "doorLeft_default_loc": (8, 24)}
            return {"DoorLeft": (0, 8), "Door_Timeline__Direction_72AE": (40, 1)}

        def u8(self, _address):
            return self.direction

        def u64(self, _address):
            return 2000

        def _component_location(self, _leaf):
            return (self.shift, 0.0, 0.0)

        def _vec3(self, _address):
            return Vec3(0.0, 0.0, 0.0)

    def is_open(shift: float, direction: int | None) -> bool | None:
        return LiveReader._door_leaves_open(Door(shift, direction), 1000)

    assert is_open(0.3, 0) and is_open(63.4, 0)
    assert not is_open(0.0, 0), "a door nobody has opened yet"
    assert not is_open(63.0, 1) and not is_open(0.0, 1)
    # A door that does not tell the direction has to move further.
    assert is_open(9.0, None) and not is_open(5.0, None)


def test_consist_pose_uses_visible_body_component_world_transform() -> None:
    class Reader:
        def u64(self, address):
            assert address == 0x108
            return 0x200

        def _uobj(self, address):
            assert address == 0x200
            return {"class_name": "StaticMeshComponent"}

        def read(self, address, size):
            assert (address, size) == (0x3D0, 64)
            return struct.pack("<8d", -0.00950057661271829, 0.008239432159979866,
                               0.6575218382392346, 0.7533305270863543, -205119, 451717, 12179, 0)

    position, rotation = LiveReader._train_render_pose(Reader(), 0x100, {"train": (8, 8)})
    assert position == Vec3(-205119, 451717, 12179)
    assert (round(rotation.x, 2), round(rotation.y, 2), round(rotation.z, 2)) == (-1.43, 82.23, 0.20)


def test_usable_text_rejects_icon_garbage() -> None:
    assert usable_text("SKALKA") == "SKALKA"
    assert usable_text("\uf640⟨") is None
    assert usable_text("9") == "9"


def test_track_curve_follows_a_bend_and_its_length() -> None:
    # A quarter of a circle with a radius of 300 m, as two points and tangents.
    radius = 30000.0
    tangent = radius * 4 * (math.sqrt(2) - 1)
    keys = [
        ((radius, 0.0, 0.0), (0.0, tangent, 0.0), (0.0, tangent, 0.0), 1),
        ((0.0, radius, 0.0), (-tangent, 0.0, 0.0), (0.0, 0.0, 0.0), 0),  # a straight line follows
        ((-50000.0, radius, 0.0), (0.0, 0.0, 0.0), (0.0, 0.0, 0.0), 0),
    ]
    curve = spline_curve(keys)
    distances = [0.0]
    for start, end in zip(curve, curve[1:]):
        distances.append(distances[-1] + math.dist(start, end))
    middle = point_on_curve(curve, distances, radius * math.pi / 4)
    assert math.dist(middle, (radius / math.sqrt(2), radius / math.sqrt(2), 0.0)) < 100
    assert point_on_curve(curve, distances, -5.0) == curve[0]
    assert point_on_curve(curve, distances, 1e9) == (-50000.0, radius, 0.0)


def test_map_draws_a_car_at_its_centre_unless_the_body_was_left_behind() -> None:
    track, body = Vec3(x=100000.0, y=0.0, z=0.0), Vec3(x=100660.0, y=0.0, z=0.0)
    assert car_center(track, body) is body
    assert car_center(track, Vec3(x=108000.0, y=0.0, z=0.0)) is track
    assert car_center(track, Vec3()) is track
    assert car_center(Vec3(), body) is body


def test_next_speed_limit_counts_only_while_the_ars_panel_blinks() -> None:
    class Reader:
        state = 0x15
        speed = 40

        def u64(self, address):
            return {0x110: 0x900}[address]

        def _uobj(self, address):
            return {"class_ptr": 5} if address == 0x900 else None

        def _class_props(self, class_ptr):
            return {"TheTimeline": (0xA0, 152)}

        def u8(self, address):
            return {0x9A2: self.state}[address]

        def i32(self, address):
            return {0x120: self.speed}[address]

    props = {"ARS_blinking": (0x10, 8), "last_blink_speed": (0x20, 4)}
    reader = Reader()
    assert LiveReader._next_speed_limit(reader, 0x100, props) == 40.0
    reader.speed = 0
    assert LiveReader._next_speed_limit(reader, 0x100, props) == 0.0
    reader.state = 0x12  # the game keeps the last speed after the blinking
    assert LiveReader._next_speed_limit(reader, 0x100, props) is None
    assert LiveReader._next_speed_limit(reader, 0x100, {}) is None


def test_a_car_stands_above_its_bogies_also_when_the_game_left_its_body_behind() -> None:
    front, back = Vec3(122244.5, -161169.3, 7634.5), Vec3(122244.5, -162489.3, 7634.5)
    for body_y, lean in ((-161850.0, 1.5), (-170000.0, 0.0)):  # a frame late; left behind
        place, turned = body_on_track(front, back, Vec3(122244.5, body_y, 7649.5), Vec3(0.0, 90.0, 1.5), 15.0)
        assert (place.x, round(place.y, 1), place.z) == (122244.5, -161829.3, 7649.5)
        assert (turned.x, turned.y, turned.z) == (0.0, 90.0, lean)
    # The rear cab faces the other way, on a slope the car leans with the track.
    _, turned = body_on_track(Vec3(0.0, 0.0, 0.0), Vec3(0.0, 1320.0, 46.1), Vec3(), Vec3(), 15.0)
    assert (round(turned.x, 1), turned.y, turned.z) == (-2.0, -90.0, 0.0)


def test_without_a_sound_reading_of_both_bogies_the_body_is_kept() -> None:
    body, turned = Vec3(5.0, 12.0, 14.0), Vec3(1.0, 89.0, 0.5)
    for broken in (Vec3(), Vec3(0.0, 90000.0, 0.0), Vec3(0.0, 650.0, 0.0)):
        assert body_on_track(Vec3(0.0, 660.0, 0.0), broken, body, turned, 15.0) == (body, turned)


def test_the_distances_of_both_bogies_are_read_at_one_moment() -> None:
    class Reader:
        reads = 0

        def read(self, address: int, size: int) -> bytes:
            Reader.reads += 1
            assert (address, size) == (1100, 16)
            return struct.pack("<2d", 700.0, 2020.0)

        def u64(self, address: int) -> int:
            return {1200: 1, 1300: 2}[address]

        def _world_at_spline_distance(self, spline: int, distance: float) -> Vec3:
            return Vec3(float(spline), distance, 0.0)

    props = {"Front Whell Distance": (100, 8), "Back Whell Distance": (108, 8),
             "current_splineBP_actor_front": (200, 8), "current_splineBP_actor_back": (300, 8)}
    assert LiveReader._bogies(Reader(), 1000, props) == (Vec3(1.0, 700.0, 0.0), Vec3(2.0, 2020.0, 0.0))
    assert Reader.reads == 1
    assert LiveReader._bogies(Reader(), 1000, {"Front Whell Distance": (100, 8)}) == (Vec3(), Vec3())


def test_a_car_on_a_bend_stands_on_the_curve_by_the_table_of_the_game() -> None:
    # Two quarters of a circle; the table has ten rows between two points, as in the game.
    radius = 30000.0
    tangent = radius * 4 * (math.sqrt(2) - 1)
    keys = [
        ((radius, 0.0, 0.0), (0.0, tangent, 0.0), (0.0, tangent, 0.0), 1),
        ((0.0, radius, 0.0), (-tangent, 0.0, 0.0), (-tangent, 0.0, 0.0), 1),
        ((-radius, 0.0, 0.0), (0.0, -tangent, 0.0), (0.0, -tangent, 0.0), 1),
    ]
    fine = spline_curve(keys, 1000)
    lengths = [0.0]
    for start, end in zip(fine, fine[1:]):
        lengths.append(lengths[-1] + math.dist(start, end))
    table = [(lengths[row * 100], row / 10) for row in range(21)]
    assert sound_table(table, 3)
    for part in range(1, 200):
        distance = lengths[-1] * part / 200
        assert abs(math.hypot(*point_by_table(keys, table, distance)[:2]) - radius) < 10  # not on a chord
        assert math.dist(point_by_table(keys, table, distance), point_on_curve(fine, lengths, distance)) < 25
    assert point_by_table(keys, table, -1.0) == keys[0][0]
    assert point_by_table(keys, table, 1e9) == keys[-1][0]


def test_an_unsound_table_of_a_track_is_not_used() -> None:
    assert not sound_table([], 2)
    assert not sound_table([(0.0, 0.0), (5.0, 1.0)], 3)  # does not reach the last point
    assert not sound_table([(0.0, 0.0), (5.0, 0.5), (4.0, 1.0)], 2)
    assert not sound_table([(0.0, 0.0), (float("nan"), 1.0)], 2)


def test_a_track_of_another_loaded_map_is_not_taken_for_the_one_now_at_its_address() -> None:
    """A new map puts another track where one of the old map was; its cars would stand far away."""

    memory: dict[int, bytes] = {}

    def track(name: str, level: int, x: float) -> None:
        reader.name, reader.level = name, level
        keys = b"".join(
            struct.pack("<fxxxx9dB7x", index, x, 1000.0 * index, 0, 0, 1000.0, 0, 0, 1000.0, 0, 1) for index in range(2)
        )
        memory[5000] = keys
        memory[4000] = struct.pack("<Qii", 5000, 2, 2)

    class Reader(LiveReader):
        name, level = "", 0

        def _uobj(self, address):
            return {"class_ptr": address, "name": self.name, "outer": self.level, "class_name": "Track"}

        def _class_props(self, class_ptr):
            return {1000: {"RootComponent": (8, 8), "Spline": (16, 8)},
                    2000: {"RelativeLocation": (0, 24), "RelativeRotation": (24, 24)},
                    3000: {"SplineCurves": (1000, 16)}}[class_ptr]

        def u64(self, address):
            return {1008: 2000, 1016: 3000}[address]

        def _vec3(self, _address):
            return Vec3(0.0, 0.0, 0.0)

        def read(self, address, size):
            return memory[5000][address - 5000:][:size] if address >= 5000 else memory[address]

    reader = Reader.__new__(Reader)
    reader.spline_cache = {}
    track("Track_12", 1, 100000.0)
    assert reader._world_at_spline_distance(1000, 500.0).x == 100000.0
    track("Track_40", 1, -300000.0)
    assert reader._world_at_spline_distance(1000, 500.0).x == -300000.0
    track("Track_40", 2, 200000.0)
    assert reader._world_at_spline_distance(1000, 500.0).x == 200000.0, "every part of the map counts its tracks from the beginning"
