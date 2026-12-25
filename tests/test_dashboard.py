import shutil
import subprocess
from pathlib import Path

import pytest


def _run_dashboard_probe(source: str) -> None:
    node = shutil.which("node")
    if node is None:
        pytest.skip("Node.js is unavailable; skipping dashboard JavaScript checks.")
    root = Path(__file__).resolve().parents[1]
    subprocess.run(
        [node, "-e", source],
        cwd=root,
        check=True,
        capture_output=True,
        text=True,
        timeout=10,
    )


def test_dashboard_layout_migrates_and_manages_columns() -> None:
    _run_dashboard_probe(
        r'''
const fs = require("fs");
const vm = require("vm");
const assert = require("assert");
const html = fs.readFileSync("src/bis_telemetry/dashboard.html", "utf8");
const script = html.split("<script>")[1].split("</script>")[0];
const start = script.indexOf("    function normalizeLayout(layout) {");
const end = script.indexOf("    function createColumn(index, count) {", start);
assert(start >= 0 && end > start, "dashboard layout helpers were not found");
const context = {
  defaultOrder: ["values", "consist", "mp", "map", "json"],
  MAX_LAYOUT_COLUMNS: 6,
};
vm.createContext(context);
vm.runInContext(script.slice(start, end) + `
globalThis.result = {
  migrated: normalizeLayout(["mp", "values"]),
  added: addLayoutColumn(normalizeLayout(["values", "consist", "mp", "map", "json"])),
  removedFirst: removeLayoutColumn({ columns: [["mp"], ["values", "consist", "map", "json"]] }, 0),
  removedSecond: removeLayoutColumn({ columns: [["values", "consist"], ["mp", "map", "json"]] }, 1),
  overLimit: addLayoutColumn({ columns: [[], [], [], [], [], []] }),
};
`, context);
const result = JSON.parse(JSON.stringify(context.result));
assert.deepStrictEqual(result.migrated, {
  columns: [["mp", "values", "consist", "map", "json"]],
});
assert.deepStrictEqual(result.added, {
  columns: [["values", "consist", "mp", "map", "json"], []],
});
assert.deepStrictEqual(result.removedFirst, {
  columns: [["mp", "values", "consist", "map", "json"]],
});
assert.deepStrictEqual(result.removedSecond, {
  columns: [["values", "consist", "mp", "map", "json"]],
});
assert.strictEqual(result.overLimit, null);
'''
    )


def test_dashboard_relay_label_includes_connected_endpoint() -> None:
    _run_dashboard_probe(
        r'''
const fs = require("fs");
const vm = require("vm");
const assert = require("assert");
const html = fs.readFileSync("src/bis_telemetry/dashboard.html", "utf8");
const script = html.split("<script>")[1].split("</script>")[0];
const start = script.indexOf("    function relayServerLabel(mp) {");
const end = script.indexOf("    function renderMp(mp) {", start);
assert(start >= 0 && end > start, "dashboard relay label helper was not found");
const context = {};
vm.createContext(context);
vm.runInContext(script.slice(start, end), context);
assert.strictEqual(
  context.relayServerLabel({ relay_connected: true, relay_running: false, relay_host: "192.168.1.23", relay_port: 27110 }),
  "vzdálený (192.168.1.23:27110)",
);
assert.strictEqual(context.relayServerLabel({ relay_connected: false, relay_running: true }), "běží");
assert.strictEqual(context.relayServerLabel({ relay_connected: false, relay_running: false }), "vypnutý");
assert.strictEqual(context.relayServerLabel({ relay_connected: true, relay_running: false }), "vzdálený (adresa neznámá)");
assert.strictEqual(context.relayServerLabel({
  relay_connected: true, relay_running: true,
  relay_host: "127.0.0.1", relay_port: 27110,
  relay_listen_host: "0.0.0.0", relay_listen_port: 27110,
}), "běží");
assert.strictEqual(context.relayServerLabel({
  relay_connected: true, relay_running: true,
  relay_host: "192.168.1.23", relay_port: 27110,
  relay_listen_host: "0.0.0.0", relay_listen_port: 27110,
}), "vzdálený (192.168.1.23:27110)");
'''
    )


def test_dashboard_train_follow_uses_stable_player_identity_and_keeps_zoom() -> None:
    _run_dashboard_probe(
        r'''
const fs = require("fs");
const vm = require("vm");
const assert = require("assert");
const html = fs.readFileSync("src/bis_telemetry/dashboard.html", "utf8");
const script = html.split("<script>")[1].split("</script>")[0];
const start = script.indexOf("    function playerMapKey(playerId) {");
const end = script.indexOf("    function drawTrainGroup(train, colors) {", start);
assert(start >= 0 && end > start, "dashboard train-follow helpers were not found");
const context = {
  selectedTrainId: null,
  trackedTrainId: null,
  hoveredTrainId: null,
  target: { player_id: "peer-a", x: 10, y: 20, consist: [] },
  view: { lon: 0, lat: 0, scale: 37 },
  mapTrainGroups: null,
  trainScreenPoint: train => ({ x: train.x, y: train.y }),
  screenToLonLat: (x, y) => ({ lon: x / 10, lat: y / 20 }),
  syncPeerSelection() {},
  requestDraw() {},
};
context.mapTrainGroups = () => [context.target];
vm.createContext(context);
vm.runInContext(script.slice(start, end) + `
const id = playerMapKey("peer-a");
selectMapTrainById(id);
const selectedCenter = { lon: view.lon, lat: view.lat, scale: view.scale };
target.x = 30;
target.y = 40;
followTrackedTrain();
const followedCenter = { lon: view.lon, lat: view.lat, scale: view.scale };
hoveredTrainId = playerMapKey("peer-b");
const selectedHighlighted = trainIsHighlighted(target);
const hoveredHighlighted = trainIsHighlighted({ player_id: "peer-b" });
const mapTrainId = trainMapId({ player_id: "peer-b", name: "remote-train" });
const localFallbackId = trainMapId({ local: true });
stopFollowingTrain();
globalThis.result = {
  id,
  mapTrainId,
  localFallbackId,
  selectedCenter,
  followedCenter,
  selectedHighlighted,
  hoveredHighlighted,
  selectedAfterStop: selectedTrainId,
  trackingAfterStop: trackedTrainId,
};
`, context);
const result = JSON.parse(JSON.stringify(context.result));
assert.strictEqual(result.id, "player:peer-a");
assert.strictEqual(result.mapTrainId, "player:peer-b");
assert.strictEqual(result.localFallbackId, "local");
assert.deepStrictEqual(result.selectedCenter, { lon: 1, lat: 1, scale: 37 });
assert.deepStrictEqual(result.followedCenter, { lon: 3, lat: 2, scale: 37 });
assert.strictEqual(result.selectedHighlighted, true);
assert.strictEqual(result.hoveredHighlighted, true);
assert.strictEqual(result.selectedAfterStop, "player:peer-a");
assert.strictEqual(result.trackingAfterStop, null);
'''
    )


def test_dashboard_map_hit_test_uses_rendered_train_car_shapes() -> None:
    _run_dashboard_probe(
        r'''
const fs = require("fs");
const vm = require("vm");
const assert = require("assert");
const html = fs.readFileSync("src/bis_telemetry/dashboard.html", "utf8");
const script = html.split("<script>")[1].split("</script>")[0];
const start = script.indexOf("    function findTrainAt(x, y, tolerance = 12) {");
const end = script.indexOf("    function setHoveredTrain(id) {", start);
assert(start >= 0 && end > start, "dashboard train hit-test helper was not found");
const localTrain = { player_id: "local" };
const remoteTrain = { player_id: "remote" };
const context = {
  drawnTrains: [
    { ...localTrain, _hitCars: [{ x: 40, y: 50, length: 30, width: 8, angle: 0 }] },
    { ...remoteTrain, _hitCars: [{ x: 100, y: 100, length: 24, width: 8, angle: Math.PI / 2 }] },
  ],
};
vm.createContext(context);
vm.runInContext(script.slice(start, end) + `
globalThis.result = [
  findTrainAt(40, 50).player_id,
  findTrainAt(65, 50).player_id,
  findTrainAt(100, 100).player_id,
  findTrainAt(150, 150),
];
`, context);
assert.deepStrictEqual(JSON.parse(JSON.stringify(context.result)), ["local", "local", "remote", null]);
'''
    )


def test_dashboard_groups_other_train_cars_by_consist_identity() -> None:
    _run_dashboard_probe(
        r'''
const fs = require("fs");
const vm = require("vm");
const assert = require("assert");
const html = fs.readFileSync("src/bis_telemetry/dashboard.html", "utf8");
const script = html.split("<script>")[1].split("</script>")[0];
const start = script.indexOf("    function fallbackConsist(train, requestedCount) {");
const end = script.indexOf("    function drawTrainGroup(train, colors) {", start);
assert(start >= 0 && end > start, "dashboard train-group helpers were not found");
const context = {
  view: { scale: 1000 },
  trainHeading: () => ({ x: 1, y: 0 }),
  toXY: (lon, lat) => ({ x: Number(lon), y: Number(lat) }),
  selectedTrainId: "consist:peer-consist",
  hoveredTrainId: null,
};
vm.createContext(context);
vm.runInContext(script.slice(start, end) + `
const records = [
  { name: "peer-car-2", consist_id: "peer-consist", map_lon: 20, map_lat: 0 },
  { name: "other-train", consist_id: "other-consist", map_lon: 50, map_lat: 0 },
  { name: "peer-car-1", consist_id: "peer-consist", map_lon: 0, map_lat: 0 },
];
const grouped = groupTrainRecords(records, null, null);
const peer = grouped.find(train => train.consist_id === "peer-consist");
const fallback = groupTrainRecords([{
  name: "counted-train", consist_id: "counted-train", wagon_count: 4, map_lon: 1, map_lat: 1,
}], null, null)[0];
const unnamedIdentity = groupTrainRecords([
  { name: "car-a", map_lon: 0, map_lat: 0 },
  { name: "car-b", map_lon: 20, map_lat: 0 },
], null, null);
globalThis.result = {
  groupCount: grouped.length,
  peerCars: peer.consist.map(car => car.name),
  peerMapId: trainMapId(peer),
  highlighted: trainIsHighlighted(peer),
  fallbackCount: fallback.consist.length,
  unnamedGroups: unnamedIdentity.length,
};
`, context);
const result = JSON.parse(JSON.stringify(context.result));
assert.strictEqual(result.groupCount, 2);
assert.deepStrictEqual(result.peerCars, ["peer-car-1", "peer-car-2"]);
assert.strictEqual(result.peerMapId, "consist:peer-consist");
assert.strictEqual(result.highlighted, true);
assert.strictEqual(result.fallbackCount, 4);
assert.strictEqual(result.unnamedGroups, 2, "unrelated trains without a shared consist ID must stay separate");
'''
    )


def test_dashboard_map_uses_train_groups_for_remote_game_trains() -> None:
    _run_dashboard_probe(
        r'''
const fs = require("fs");
const vm = require("vm");
const assert = require("assert");
const html = fs.readFileSync("src/bis_telemetry/dashboard.html", "utf8");
const script = html.split("<script>")[1].split("</script>")[0];
const start = script.indexOf("    function trainList(data) {");
const end = script.indexOf("    function findMapTrainById(id) {", start);
assert(start >= 0 && end > start, "dashboard map train grouping was not found");
const localTrain = {
  name: "local-cab", consist_id: "local-consist", possessed: true,
  map_lon: 1, map_lat: 0, wagon_count: 2, rotation: { y: 0 },
};
const context = {
  latest: {
    train: localTrain,
    trains: [
      localTrain,
      { name: "peer-car-2", consist_id: "peer-consist", map_lon: 20, map_lat: 0, rotation: { y: 0 } },
      { name: "single-train", consist_id: "single-train", map_lon: 50, map_lat: 0, wagon_count: 3 },
      { name: "peer-car-1", consist_id: "peer-consist", map_lon: 0, map_lat: 0, rotation: { y: 0 } },
    ],
    consist: [
      { name: "local-cab", map_lon: 1, map_lat: 0 },
      { name: "local-wagon", map_lon: 2, map_lat: 0 },
    ],
  },
  latestMp: { player_id: "local-player" },
  mapData: { transform: { a: 1, b: 0, flip_y: false } },
  view: { scale: 1000 },
  project: (lon, lat) => ({ x: Number(lon), y: Number(lat) }),
  toXY: (lon, lat) => ({ x: Number(lon), y: Number(lat) }),
};
vm.createContext(context);
vm.runInContext(script.slice(start, end) + `
const trains = mapTrainGroups();
const local = trains.find(train => train.player_id === "local-player");
const peer = trains.find(train => train.consist_id === "peer-consist");
const single = trains.find(train => train.consist_id === "single-train");
globalThis.result = {
  groups: trains.length,
  localCars: local.consist.map(car => car.name),
  peerCars: peer.consist.map(car => car.name),
  singleCars: single.consist.length,
  peerId: trainMapId(peer),
};
`, context);
const result = JSON.parse(JSON.stringify(context.result));
assert.strictEqual(result.groups, 3);
assert.deepStrictEqual(result.localCars, ["local-cab", "local-wagon"]);
assert.deepStrictEqual(result.peerCars, ["peer-car-1", "peer-car-2"]);
assert.strictEqual(result.singleCars, 3);
assert.strictEqual(result.peerId, "consist:peer-consist");
'''
    )


def test_dashboard_car_dimensions_scale_without_caps_or_gaps() -> None:
    _run_dashboard_probe(
        r'''
const fs = require("fs");
const vm = require("vm");
const assert = require("assert");
const html = fs.readFileSync("src/bis_telemetry/dashboard.html", "utf8");
const script = html.split("<script>")[1].split("</script>")[0];
const start = script.indexOf("    function estimatedCarSpacing() {");
const end = script.indexOf("    function carCenters(train, cars) {", start);
assert(start >= 0 && end > start, "dashboard car-size helpers were not found");
const context = { view: { scale: 1000 } };
vm.createContext(context);
vm.runInContext(script.slice(start, end) + `
globalThis.result = {
  uneven: carDimensions([{ x: 0, y: 0 }, { x: 100, y: 0 }, { x: 220, y: 0 }]),
  zoomedSingle: (() => {
    view.scale = 10000;
    return carDimensions([{ x: 0, y: 0 }])[0];
  })(),
};
`, context);
const result = JSON.parse(JSON.stringify(context.result));
assert.deepStrictEqual(result.uneven.map(size => size.length), [100, 120, 120]);
for (let index = 0; index < result.uneven.length - 1; index++) {
  const distance = index === 0 ? 100 : 120;
  assert((result.uneven[index].length + result.uneven[index + 1].length) / 2 >= distance);
}
assert.strictEqual(result.zoomedSingle.length, 195);
assert(Math.abs(result.zoomedSingle.width - 195 * 2.8 / 19.5) < 1e-9);
'''
    )


def test_dashboard_polling_waits_for_each_request_before_scheduling_next() -> None:
    _run_dashboard_probe(
        r'''
const fs = require("fs");
const vm = require("vm");
const assert = require("assert");
const html = fs.readFileSync("src/bis_telemetry/dashboard.html", "utf8");
const script = html.split("<script>")[1].split("</script>")[0];
const start = script.indexOf("    function startPolling(task, intervalMs) {");
const end = script.indexOf("    async function loadMap() {", start);
assert(start >= 0 && end > start, "dashboard polling helper was not found");
const timers = [];
let timerId = 0;
const context = {
  setTimeout(callback, delay) {
    const id = ++timerId;
    timers.push({ id, callback, delay });
    return id;
  },
  clearTimeout(id) {
    const index = timers.findIndex(timer => timer.id === id);
    if (index >= 0) timers.splice(index, 1);
  },
};
vm.createContext(context);
vm.runInContext(script.slice(start, end) + `globalThis.startPollingProbe = startPolling;`, context);
(async () => {
  let calls = 0, active = 0, maxActive = 0, releaseFirst;
  const stop = context.startPollingProbe(async () => {
    calls++;
    active++;
    maxActive = Math.max(maxActive, active);
    if (calls === 1) await new Promise(resolve => { releaseFirst = resolve; });
    active--;
  }, 100);
  assert.strictEqual(calls, 1);
  assert.strictEqual(active, 1);
  assert.strictEqual(timers.length, 0, "next poll must wait until the current request finishes");
  releaseFirst();
  await new Promise(resolve => setImmediate(resolve));
  assert.strictEqual(timers.length, 1);
  assert.strictEqual(timers[0].delay, 100);
  const next = timers.shift();
  next.callback();
  assert.strictEqual(calls, 2);
  stop();
  await new Promise(resolve => setImmediate(resolve));
  assert.strictEqual(maxActive, 1, "poll requests must never overlap");
  assert.strictEqual(timers.length, 0, "stopping polling must prevent another scheduled request");
})().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
'''
    )


def test_dashboard_predictor_interpolates_between_polls() -> None:
    _run_dashboard_probe(
        r'''
const fs = require("fs");
const vm = require("vm");
const assert = require("assert");
const html = fs.readFileSync("src/bis_telemetry/dashboard.html", "utf8");
const script = html.split("<script>")[1].split("</script>")[0];
const start = script.indexOf("    function remoteList(mp) {");
const end = script.indexOf("    function mapCoordinates(value) {", start);
assert(start >= 0 && end > start, "dashboard predictor helpers were not found");
const context = {
  nowMs: 10000,
  Date: { now: function() { return context.nowMs; } },
};
vm.createContext(context);
vm.runInContext(script.slice(start, end) + `
function mapCoordinates(value) {
  return value && value.map_lon != null ? { lon: Number(value.map_lon), lat: Number(value.map_lat) } : null;
}
function worldToLonLat() { return null; }
function trainScreenPoint() { return { x: 0, y: 0 }; }
function fallbackConsist() { return []; }
const trainA = { map_lon: 14.0, map_lat: 50.0, rotation: { y: 0 }, consist: [] };
const trainB = { map_lon: 14.01, map_lat: 50.0, rotation: { y: 90 }, consist: [] };
predictorRecord("player:x", trainA);
nowMs = 10100;
predictorRecord("player:x", trainB);
nowMs = 10220;
const atSecond = smoothedTrain(trainB, "player:x");
const delay = predictorDelayMs(trainHistory.get("player:x"));
nowMs = 10300;
const extrapolated = smoothedTrain(trainB, "player:x");
globalThis.result = { delay, atSecond: atSecond.map_lon, extrapolated: extrapolated.map_lon };
`, context);
const result = JSON.parse(JSON.stringify(context.result));
assert(result.delay <= 200);
assert(result.atSecond > 14.0 && result.atSecond <= 14.01);
assert(result.extrapolated > result.atSecond);
'''
    )

