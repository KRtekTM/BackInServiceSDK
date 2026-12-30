import importlib.util
import json
import math
import shutil
import subprocess
from pathlib import Path

import pytest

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


def test_map_contains_vltava_river() -> None:
    payload = load_map()
    rivers = payload["rivers"]
    assert len(rivers) == 1
    river = rivers[0]
    assert river["name"] == "Vltava"
    assert river["label"] is not None
    segments = river["segments"]
    assert segments
    coords = [coord for segment in segments for coord in segment]
    # The river extends far beyond the metro bbox (Prague boards).
    assert len(coords) >= 400
    for lon, lat in coords:
        assert 13.85 <= lon <= 14.95, (lon, lat)
        assert 49.65 <= lat <= 50.45, (lon, lat)
    lons = [coord[0] for coord in coords]
    lats = [coord[1] for coord in coords]
    assert min(lats) < 50.0, "Vltava must extend south of Prague"
    assert max(lats) > 50.15, "Vltava must extend north of Prague"
    label_lon, label_lat = river["label"]
    assert 14.25 <= label_lon <= 14.62
    assert 50.0 <= label_lat <= 50.15
    assert "Vltava" in payload["attribution"]
    assert any(
        abs(coord[0] - 14.41) < 0.06 and abs(coord[1] - 50.08) < 0.06
        for coord in coords
    ), "Vltava geometry must pass through central Prague"


def test_dashboard_draw_renders_vltava_river() -> None:
    node = shutil.which("node")
    if node is None:
        pytest.skip("Node.js is unavailable; skipping the executable dashboard river test.")
    root = Path(__file__).resolve().parents[1]
    probe = r'''
const fs = require("fs");
const vm = require("vm");
const assert = require("assert");
const html = fs.readFileSync("src/bis_telemetry/dashboard.html", "utf8");
const script = html.split("<script>")[1].split("</script>")[0];
const start = script.indexOf("    function draw() {");
const end = script.indexOf("    function tooltipHtml(train)", start);
assert(start >= 0 && end > start, "dashboard draw() was not found");
const strokes = [];
const texts = [];
const context = {
  mapData: {
    rivers: [{ name: "Vltava", label: [14.45, 50.08], segments: [[[14.44, 50.07], [14.46, 50.09]]] }],
    metro_lines: [],
    game_tracks: [],
    metro_stations: [],
    game_stations: [],
  },
  view: { scale: 80 },
  canvas: { clientWidth: 1000, clientHeight: 800, width: 1000, height: 800 },
  ctx: {
    save() {}, restore() {}, beginPath() {}, rect() {}, clip() {},
    fillRect() {}, clearRect() {}, setTransform() {},
    fillText(text) { texts.push(text); },
    arc() {}, fill() {}, stroke() {},
  },
  drawnTrains: [],
  drag: null,
  mapPointer: null,
  themeColors: () => ({ mapBg: "#141414", other: "#3a3a3a", label: "#dfe", station: "#ddd", text: "#9aa", accent: "#75AC40" }),
  project: (lon, lat) => ({ x: 500 + (lon - 14.45) * 1000, y: 400 - (lat - 50.08) * 1000 }),
  drawLine: (coords, color, width) => { strokes.push({ coords, color, width }); },
  mapTrainGroups: () => [],
};
vm.createContext(context);
vm.runInContext(script.slice(start, end) + `
globalThis.__draw = draw;
`, context);
context.__draw();
assert(strokes.length === 1, JSON.stringify(strokes));
assert(strokes[0].color === "#2e86c1", JSON.stringify(strokes));
assert.deepStrictEqual(strokes[0].coords, [[14.44, 50.07], [14.46, 50.09]]);
assert(texts.includes("Vltava"), JSON.stringify(texts));
'''
    subprocess.run([node, "-e", probe], cwd=root, check=True, capture_output=True, text=True, timeout=10)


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


def test_dashboard_uses_local_track_tangent_for_each_car() -> None:
    node = shutil.which("node")
    if node is None:
        pytest.skip("Node.js is unavailable; skipping the executable dashboard geometry test.")
    root = Path(__file__).resolve().parents[1]
    probe = r'''
const fs = require("fs");
const vm = require("vm");
const assert = require("assert");
const html = fs.readFileSync("src/bis_telemetry/dashboard.html", "utf8");
const script = html.split("<script>")[1].split("</script>")[0];
const start = script.indexOf("    function mapCoordinates(value)");
const end = script.indexOf("    function drawTrainGroup(train, colors)");
assert(start >= 0 && end > start, "dashboard map helpers were not found");
const mapData = {
  transform: {
    lat0: 50.08, lon0: 14.45, mx: 71435.97914685917, my: 110540,
    a: 1, b: 0, tx: 0, ty: 0, flip_y: false,
  },
  game_tracks: [{ coordinates: [
    [14.45, 50.08], [14.4507, 50.08], [14.4507, 50.08045],
  ] }],
};
const context = {
  mapData,
  view: { lon: 14.45, lat: 50.08, scale: 1000 },
  canvas: { clientWidth: 1000, clientHeight: 800 },
  cachedTrackMap: null,
  cachedTrackGeometry: [],
  LON0: 14.45,
  LAT0: 50.08,
  MX: 71435.97914685917,
  MY: 110540,
  toXY: (lon, lat) => ({ x: (lon - 14.45) * 71435.97914685917, y: (lat - 50.08) * 110540 }),
  project: (lon, lat) => ({ x: 500 + (lon - 14.45) * 71435.97914685917, y: 400 - (lat - 50.08) * 110540 }),
};
vm.createContext(context);
vm.runInContext(script.slice(start, end) + `
globalThis.probe = { carCenters, mapPlanePosition, nearestTrackSample, trainHeading };
`, context);
const { carCenters, mapPlanePosition, nearestTrackSample, trainHeading } = context.probe;
const eastbound = { map_lon: 14.45035, map_lat: 50.08, rotation: { y: 0 } };
const northbound = { map_lon: 14.4507, map_lat: 50.080225, rotation: { y: 90 } };
const eastTangent = nearestTrackSample(mapPlanePosition(eastbound), trainHeading({ rotation: eastbound.rotation })).direction;
const northTangent = nearestTrackSample(mapPlanePosition(northbound), trainHeading({ rotation: northbound.rotation })).direction;
assert(Math.abs(eastTangent.x) > 0.99 && Math.abs(eastTangent.y) < 0.02, JSON.stringify(eastTangent));
assert(northTangent.y < -0.99 && Math.abs(northTangent.x) < 0.02, JSON.stringify(northTangent));
const centers = carCenters({ rotation: { y: 0 } }, [eastbound, northbound]);
const expectedEast = context.project(eastbound.map_lon, eastbound.map_lat);
const expectedNorth = context.project(northbound.map_lon, northbound.map_lat);
assert(Math.abs(centers[0].x - expectedEast.x) < 1e-6);
assert(Math.abs(centers[1].x - expectedNorth.x) < 1e-6);
'''
    subprocess.run([node, "-e", probe], cwd=root, check=True, capture_output=True, text=True, timeout=10)


def test_dashboard_tells_playable_parts_of_lines_apart() -> None:
    node = shutil.which("node")
    if node is None:
        pytest.skip("Node.js is unavailable; skipping the executable dashboard line test.")
    root = Path(__file__).resolve().parents[1]
    probe = r'''
const fs = require("fs");
const vm = require("vm");
const assert = require("assert");
const html = fs.readFileSync("src/bis_telemetry/dashboard.html", "utf8");
const script = html.split("<script>")[1].split("</script>")[0];
const start = script.indexOf("    const PLAYABLE_M");
const end = script.indexOf("    function tooltipHtml(train)", start);
assert(start >= 0 && end > start, "dashboard line helpers were not found");
const mapData = JSON.parse(fs.readFileSync("data/prague_metro.json", "utf8"));
const texts = [];
const context = {
  mapData,
  canvas: { clientWidth: 1000, clientHeight: 800 },
  toXY: (lon, lat) => ({ x: (lon - 14.45) * 71436, y: (lat - 50.08) * 110540 }),
  project: (lon, lat) => ({ x: 500 + (lon - 14.45) * 2000, y: 400 - (lat - 50.08) * 3000 }),
  ctx: { save() {}, restore() {}, beginPath() {}, rect() {}, fill() {}, stroke() {},
    measureText: () => ({ width: 40 }), fillText(text) { texts.push(text); } },
};
vm.createContext(context);
vm.runInContext(script.slice(start, end) + "globalThis.probe = { lineSections, drawLineLabels };", context);
const parts = {};
for (const line of mapData.metro_lines) {
  parts[line.ref] = context.probe.lineSections(line);
  context.probe.drawLineLabels(line, { mapBg: "#141414", label: "#dfe", closed: 0.4 });
}
// Line A: closed from Nemocnice Motol to Dejvická, then playable to the depot.
assert.deepStrictEqual(Array.from(parts.A, part => part.playable), [false, true]);
const border = parts.A[1].coordinates[0][0];
assert(border > 14.38 && border < 14.394, String(border));
// The approximate part ends right where the tracks of the game begin.
assert.deepStrictEqual(parts.A[0].coordinates.at(-1), parts.A[1].coordinates[0]);
assert.deepStrictEqual(Array.from(parts.B, part => part.playable), [false]);
assert.deepStrictEqual(Array.from(parts.C, part => part.playable), [false]);
assert.deepStrictEqual(texts, ["Linka A", "Linka A", "Linka B", "Linka B", "Linka C", "Linka C"]);
'''
    subprocess.run([node, "-e", probe], cwd=root, check=True, capture_output=True, text=True, timeout=10)


def test_dashboard_header_prefers_the_multiplayer_name() -> None:
    node = shutil.which("node")
    if node is None:
        pytest.skip("Node.js is unavailable; skipping the executable dashboard name test.")
    root = Path(__file__).resolve().parents[1]
    probe = r'''
const fs = require("fs");
const vm = require("vm");
const assert = require("assert");
const html = fs.readFileSync("src/bis_telemetry/dashboard.html", "utf8");
const start = html.indexOf("    function ownPlayerName()");
const end = html.indexOf("    let telemetryPollFailures", start);
assert(start >= 0 && end > start, "ownPlayerName was not found");
const name = (latest, latestMp) => vm.runInNewContext(html.slice(start, end) + "ownPlayerName()", { latest, latestMp });
const game = { player_name: "Ondra" };
assert.strictEqual(name(game, { relay_host: "127.0.0.1", name: "Vlastní" }), "Vlastní");
assert.strictEqual(name(game, { relay_host: null, name: "Vlastní" }), "Ondra");
assert.strictEqual(name(game, null), "Ondra");
assert.strictEqual(name(null, null), "—");
'''
    subprocess.run([node, "-e", probe], cwd=root, check=True, capture_output=True, text=True, timeout=10)


def test_map_knows_every_signal_of_the_game() -> None:
    signals = load_map()["game_signals"]
    keys = [item["key"] for item in signals]
    assert len(keys) == len(set(keys)) == 114
    # A number used twice in the game has a key by its place, as in telemetry.
    assert all(item["key"] == str(item["id"]) or item["key"].startswith("signal:") for item in signals)


def test_map_tracks_follow_the_curves_of_the_game() -> None:
    # Signals stand by the track. Straight lines between the points of a track
    # and mirrored tracks left them up to 27 m away.
    data = load_map()
    scale = data["transform"]

    def metres(lon: float, lat: float) -> tuple[float, float]:
        return lon * scale["mx"], lat * scale["my"]

    def distance(p, a, b) -> float:
        dx, dy = b[0] - a[0], b[1] - a[1]
        t = ((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / (dx * dx + dy * dy or 1)
        t = max(0.0, min(1.0, t))
        return math.hypot(p[0] - a[0] - dx * t, p[1] - a[1] - dy * t)

    tracks = [[metres(*point) for point in track["coordinates"]] for track in data["game_tracks"]]
    for signal in data["game_signals"]:
        if signal["id"] == 808080:  # out of the way in the game itself
            continue
        place = metres(*world_to_lonlat(signal["world_x"], signal["world_y"]))
        assert min(distance(place, a, b) for track in tracks for a, b in zip(track, track[1:])) < 8, signal["id"]


def test_dashboard_shows_signals_and_their_aspects_when_zoomed_in() -> None:
    node = shutil.which("node")
    if node is None:
        pytest.skip("Node.js is unavailable; skipping the executable dashboard signal test.")
    root = Path(__file__).resolve().parents[1]
    probe = r'''
const fs = require("fs");
const vm = require("vm");
const assert = require("assert");
const html = fs.readFileSync("src/bis_telemetry/dashboard.html", "utf8");
const script = html.split("<script>")[1].split("</script>")[0];
const start = script.indexOf("    // What the lamps of a signal show");
const end = script.indexOf("    // A line of the real network belongs", start);
assert(start >= 0 && end > start, "drawSignals() was not found");
const texts = JSON.parse(fs.readFileSync("src/bis_telemetry/locales/cs.json", "utf8"));
let fills = [];
const context = {
  t: (key, values = {}) => texts["dashboard." + key].replace("{number}", values.number), esc: String,
  mapData: { game_signals: [
    { key: "1505", id: 1505, world_x: 100, world_y: 100, heading: 0 },
    { key: "8502", id: 8502, world_x: 300, world_y: 300, axis: 90 },
    { key: "signal:1:2:3", id: 8551, world_x: 300, world_y: 300, axis: 90 },
    { key: "9999", id: 9999, world_x: 90000, world_y: 90000, heading: 0 },
  ] },
  latest: { signals: { "1505": 4, "8502": 5 } },
  view: { scale: 100 }, drawnSignals: [],
  canvas: { clientWidth: 1000, clientHeight: 800 },
  ctx: { save() {}, restore() {}, beginPath() {}, moveTo() {}, lineTo() {}, arc() {}, stroke() {},
    fill() { fills.push(this.fillStyle); }, fillText(text) { fills.push(text); }, measureText: () => ({ width: 24 }) },
  projectedPosition: value => ({ x: value.world_position.x, y: value.world_position.y }),
};
vm.createContext(context);
vm.runInContext(script.slice(start, end) + "\nglobalThis.api = { drawSignals, findSignalAt, signalTooltipHtml };", context);
context.api.drawSignals({ text: "#abc" });
assert.strictEqual(fills.length, 0, "hidden in the overview");
context.view.scale = 600;
context.api.drawSignals({ text: "#abc" });
assert.deepStrictEqual(fills, ["#abc", "#2ecc40", "#ffd21f", "#ff3b30", "#8a8f98", "1505", "8502", "8551"]);
const second = context.drawnSignals[2];
assert(Math.abs(second.x - 300) < 0.01 && second.y < 295, "signals on one post are drawn along their track");
assert(/8502.*stůj/.test(context.api.signalTooltipHtml(context.api.findSignalAt(301, 301))));
assert(/8551.*nehlásí/.test(context.api.signalTooltipHtml(context.api.findSignalAt(second.x, second.y - 2))));
assert.strictEqual(context.api.findSignalAt(600, 600), null);
'''
    subprocess.run([node, "-e", probe], cwd=root, check=True, capture_output=True, text=True, timeout=10, encoding="utf-8")


def test_line_follows_the_tracks_of_the_game() -> None:
    data = load_map()
    line = next(item for item in data["metro_lines"] if item["ref"] == "A")
    scale = data["transform"]

    def metres(coord) -> tuple[float, float]:
        return coord[0] * scale["mx"], coord[1] * scale["my"]

    def away(point, path) -> float:
        best = math.inf
        for a, b in zip(path, path[1:]):
            dx, dy = b[0] - a[0], b[1] - a[1]
            t = max(0.0, min(1.0, ((point[0] - a[0]) * dx + (point[1] - a[1]) * dy) / (dx * dx + dy * dy or 1.0)))
            best = min(best, math.hypot(a[0] + dx * t - point[0], a[1] + dy * t - point[1]))
        return best

    game = [[metres(coord) for coord in track["coordinates"]] for track in data["game_tracks"]]
    assert len(line["tracks"]) == 2
    for track in line["tracks"]:
        path = [metres(coord) for coord in track]
        assert max(min(away(point, other) for other in game) for point in path) < 2
        # Smooth all the way: no corner where one track passes into another.
        for a, b, c in zip(path, path[1:], path[2:]):
            turn = math.atan2(c[1] - b[1], c[0] - b[0]) - math.atan2(b[1] - a[1], b[0] - a[0])
            assert abs(math.degrees(math.remainder(turn, math.tau))) < 13
    # Every platform of the line lies by both of them, or between them.
    for station in data["game_stations"]:
        point = metres((station["lon"], station["lat"]))
        assert min(away(point, [metres(coord) for coord in track]) for track in line["tracks"]) < 30, station["name"]
    # Lines the game has no tracks for keep their approximate shape.
    assert all("tracks" not in item for item in data["metro_lines"] if item["ref"] != "A")


def test_map_in_the_game_matches_the_map_data() -> None:
    root = Path(__file__).resolve().parents[1]
    spec = importlib.util.spec_from_file_location("build_map_lua", root / "_analysis" / "build_map_lua.py")
    assert spec is not None and spec.loader is not None
    builder = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(builder)
    made = builder.build(json.loads(builder.SOURCE.read_text(encoding="utf-8")))
    assert builder.TARGET.read_text(encoding="utf-8") == made, "run python _analysis/build_map_lua.py"
