from bis_telemetry.mapdata import load_map, station_name, world_to_lonlat
from bis_telemetry.mock import mock_snapshot


def test_map_contains_prague_and_game_stations() -> None:
    payload = load_map()
    refs = {line["ref"] for line in payload["metro_lines"]}
    assert refs == {"A", "B", "C"}
    names = {station["name"] for station in payload["game_stations"]}
    assert "Skalka" in names
    assert "Dejvická" in names
    assert payload["game_tracks"]


def test_world_to_lonlat_places_skalka() -> None:
    mapped = world_to_lonlat(-365789.6271576178, 806679.7047821776)
    assert mapped is not None
    lon, lat = mapped
    assert abs(lon - 14.5079667) < 0.003
    assert abs(lat - 50.0684647) < 0.003
    assert station_name("2") == "Skalka"
    assert station_name("13") == "Dejvická"


def test_mock_train_has_map_position() -> None:
    snapshot = mock_snapshot(now=1_700_000_000.0)
    assert snapshot.train.map_lon is not None
    assert snapshot.train.map_lat is not None
    assert 14.3 < snapshot.train.map_lon < 14.6
    assert 50.0 < snapshot.train.map_lat < 50.2
