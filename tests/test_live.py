from bis_telemetry.live import (
    align_consist_position,
    annotate_consist,
    decode_fname_entry,
    format_timespan,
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


def test_usable_text_rejects_icon_garbage() -> None:
    assert usable_text("SKALKA") == "SKALKA"
    assert usable_text("\uf640⟨") is None
    assert usable_text("9") == "9"
