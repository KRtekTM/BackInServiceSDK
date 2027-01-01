import json
import re
import shutil
import subprocess
from pathlib import Path

import pytest


# The texts of the page as it gets them from the server, for the parts of its script that show some.
TEXTS = r'''
const page = language => {
  const all = JSON.parse(fs.readFileSync(`src/bis_telemetry/locales/${language}.json`, "utf8"));
  return { language, texts: Object.fromEntries(Object.entries(all).filter(([key]) => key.startsWith("dashboard."))) };
};
const speak = (context, language) => vm.runInContext(
  script.slice(script.indexOf("    let language = "), script.indexOf("    function useTexts(")) +
  `texts = ${JSON.stringify(page(language).texts)};`, context);
'''


def _run_dashboard_probe(source: str) -> None:
    node = shutil.which("node")
    if node is None:
        pytest.skip("Node.js is unavailable; skipping dashboard JavaScript checks.")
    root = Path(__file__).resolve().parents[1]
    subprocess.run(
        [node, "-e", source.replace("//TEXTS", TEXTS)],
        cwd=root,
        check=True,
        capture_output=True,
        text=True,
        encoding="utf-8",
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
//TEXTS
speak(context, "cs");
vm.runInContext(script.slice(start, end), context);
assert.strictEqual(
  context.relayServerLabel({ relay_connected: true, relay_running: false, relay_host: "192.168.1.23", relay_port: 27110 }),
  "vzdálený (192.168.1.23:27110)",
);
assert.strictEqual(context.relayServerLabel({ relay_connected: false, relay_running: true }), "běží");
assert.strictEqual(
  context.relayServerLabel({ transport: "steam", relay_connected: true, relay_running: false, relay_host: "", relay_port: 0 }),
  "není potřeba, místnost jde přes Steam",
);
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


def test_every_text_the_page_asks_for_exists() -> None:
    root = Path(__file__).resolve().parents[1]
    html = (root / "src" / "bis_telemetry" / "dashboard.html").read_text(encoding="utf-8")
    known = {key for key in json.loads((root / "src/bis_telemetry/locales/cs.json").read_text(encoding="utf-8")) if key.startswith("dashboard.")}
    asked = set(re.findall(r'"(dashboard\.[a-z0-9_.]+[a-z0-9_])"', html))
    asked |= {f"dashboard.{key}" for call in re.findall(r"\b(?:t|showStatus)\(([^{}\n]*)", html) for key in re.findall(r'"([a-z0-9_]+(?:\.[a-z0-9_]+)*)"', call)}
    asked |= {f"dashboard.{key}" for key in re.findall(r'"((?:signal|group|panel|room)\.[a-z0-9_]+)"', html)}
    asked |= {"dashboard.room.kick_ask", "dashboard.room.block_ask"}
    asked -= {"dashboard._ask", "dashboard.wagon", "dashboard.relay"}  # parts of the code, not texts
    assert asked == known
    data = json.loads((root / "data" / "prague_metro.json").read_text(encoding="utf-8"))
    assert data["attribution"] == json.loads((root / "src/bis_telemetry/locales/cs.json").read_text(encoding="utf-8"))["dashboard.map.data"], "new data have to be told in every language"


def test_names_from_others_stay_text_on_the_page() -> None:
    _run_dashboard_probe(
        r'''
const fs = require("fs");
const vm = require("vm");
const assert = require("assert");
const html = fs.readFileSync("src/bis_telemetry/dashboard.html", "utf8");
const script = html.split("<script>")[1].split("</script>")[0];
const cut = (from, to) => script.slice(script.indexOf(from), script.indexOf(to, script.indexOf(from)));
const context = { mapData: null, element: {} };
context.document = { getElementById: () => context.element };
vm.createContext(context);
//TEXTS
for (const language of ["cs", "en", "de", "ru", "uk"]) {
  context.element = {};
  const fresh = vm.createContext({ ...context, document: { getElementById: () => context.element } });
  speak(fresh, language);
  const evil = `<img src=x onerror="alert('1')">{name}&`;
  vm.runInContext(cut("    function formatValue(", "    function consistType(") + cut("    function stationLabel(", "    function themeColors(") +
    cut("    function tooltipHtml(", "    function findTrainAt(") + cut("    function signalTooltipHtml(", "    // A line of the real") +
    cut("    function carSlice(", "    function readJson("), fresh);
  fresh.evil = evil;
  vm.runInContext(`globalThis.shown = [
    tooltipHtml({ remote: true, player_name: evil, name: evil, vehicle_number: evil, sequence_number: evil, destination: evil, station_id: evil,
      speed: evil, speed_limit: evil, next_speed_limit: evil, passengers: evil }),
    signalTooltipHtml({ signal: { id: evil }, aspect: null })];
    renderConsist({ consist: [{ role: evil, train_type: evil }], train: {} });`, fresh);
  for (const text of [...fresh.shown, context.element.innerHTML]) {
    assert(!text.includes("<img") && text.includes("&#60;img src=x onerror=&#34;alert(&#39;1&#39;)&#34;&#62;{name}&#38;"), text);
  }
  assert(!/undefined|(train|consist|signal)\.[a-z]/.test(fresh.shown.join()), fresh.shown.join());
  const numbers = vm.runInContext(`[
    fleetNumber({ evc: "3925.1", consist: [{ vehicle_number: "1014" }, null, { vehicle_number: "1017", possessed: true }] }),
    fleetNumber({ evc: "3925.1", consist: [{ vehicle_number: "1014" }, {}] }), fleetNumber({ evc: "3925.1", vehicle_number: "1020" }),
    fleetNumber({ evc: "3925.1" })]`, fresh);
  assert.deepStrictEqual([...numbers], ["1017", "1014", "1020", "—"]);
}
'''
    )


def test_open_page_changes_its_language_with_the_game() -> None:
    """The whole script of the page over a document that only remembers what was put into it."""
    _run_dashboard_probe(
        r'''
const fs = require("fs");
const vm = require("vm");
const assert = require("assert");
const html = fs.readFileSync("src/bis_telemetry/dashboard.html", "utf8");
const script = html.split("<script>")[1].split("</script>")[0];
//TEXTS
const made = [];
class Element {
  constructor() {
    this.dataset = {}; this.children = []; this.parts = {}; this.attributes = {}; this.clientWidth = 800; this.clientHeight = 600;
    this.style = { setProperty() {} };
    const names = new Set();
    this.classList = { add: name => names.add(name), remove: name => names.delete(name), contains: name => names.has(name) || String(this.className || "").split(" ").includes(name),
      toggle: (name, on = !names.has(name)) => { on ? names.add(name) : names.delete(name); } };
    made.push(this);
  }
  append(...items) { items.forEach(item => { if (item instanceof Element) { item.parentElement = this; this.children.push(item); } }); }
  appendChild(item) { this.append(item); }
  insertBefore(item) { if (!this.children.includes(item)) this.append(item); }
  replaceChildren(...items) { this.children = []; this.append(...items); }
  get lastElementChild() { return this.children[this.children.length - 1]; }
  get parentElement_() { return this.parentElement; }
  remove() { const list = this.parentElement.children; list.splice(list.indexOf(this), 1); }
  querySelector(name) { return this.parts[name] ||= new Element(); }
  querySelectorAll() { return []; }
  setAttribute(name, value) { this.attributes[name] = value; }
  removeAttribute(name) { delete this.attributes[name]; }
  addEventListener() {} contains() { return false; } closest() { return null; }
  getBoundingClientRect() { return { left: 0, top: 0, width: 800, height: 600 }; }
  getContext() { return new Proxy({}, { get: (own, name) => name in own ? own[name] : () => ({ width: 10 }), set: (own, name, value) => { own[name] = value; return true; } }); }
}
const byId = {};
const root = new Element();
for (const [, tag, id] of html.matchAll(/<([a-z0-9]+)[^>]*? id="([^"]+)"/g)) byId[id] = new Element();
for (const [, key] of html.split("<script>")[0].matchAll(/data-text="([^"]+)"/g)) new Element().dataset.text = key;
for (const [, key] of html.matchAll(/data-title="([^"]+)"/g)) new Element().dataset.title = key;
const fixed = made.filter(item => item.dataset.text || item.dataset.title);
byId.texts.textContent = JSON.stringify(page("cs"));
let spoken = "cs";
const train = { possessed: true, left_door_open: true, right_door_open: false, station_id: 1 };
const answers = {
  "/telemetry": () => ({ connected: true, train, trains: [train], consist: [{ role: "wagon" }], clock: {}, hud: {} }),
  "/mp": () => ({ connected: true, name: "Eva", role: "host", blocked: [{ id: "2", name: "Jan" }], room: { max_players: 8 },
    players: [{ player_id: "1", name: "Petr", rights: ["kick", "block"], has_state: true, seen_ms: Date.now(), stats: { level: 5, experience: 12000, money: 3 } }] }),
  "/health": () => ({ language: spoken, game_steam_build: 1, sdk_version: "2" }),
  "/texts": () => page(spoken),
  "/map": () => ({ attribution: "" }),
};
const failures = [];
const context = {
  document: { documentElement: root, body: new Element(), getElementById: id => byId[id], createElement: () => new Element(), createTextNode: () => null,
    querySelectorAll: name => name === "[data-text]" ? made.filter(item => item.dataset.text) : name === "[data-title]" ? made.filter(item => item.dataset.title) : [] },
  window: { addEventListener() {}, devicePixelRatio: 1 }, localStorage: { getItem: () => null, setItem() {}, removeItem() {} },
  getComputedStyle: () => ({ getPropertyValue: () => "1" }), ResizeObserver: class { observe() {} }, performance, AbortController,
  requestAnimationFrame: () => 0, cancelAnimationFrame() {}, console: { warn: (...parts) => failures.push(parts.join(" ")) },
  setTimeout: (task, ms) => setTimeout(task, Math.min(ms, 20)).unref(), clearTimeout,
  fetch: async path => ({ ok: true, json: async () => answers[path]() }),
};
context.window.devicePixelRatio = 1;
vm.createContext(context);
vm.runInContext(script, context);
const wait = () => new Promise(done => setTimeout(done, 200));
const seen = () => made.filter(item => item.textContent !== undefined).map(item => item.textContent);
(async () => {
  await wait();
  assert.strictEqual(byId.status.textContent, "Připojeno");
  assert(byId.consist.innerHTML.includes("1. vůz"));
  assert.strictEqual(byId.editLayout.textContent, "Upravit rozložení");
  for (const language of ["de", "ru"]) {
    spoken = language;
    await wait();
    const own = page(language).texts;
    const say = (key, values = {}) => own["dashboard." + key].replace(/\{(\w+)\}/g, (_, name) => values[name]);
    assert.strictEqual(root.lang, language);
    assert.strictEqual(context.document.title, say("page_title", { game: 1, sdk: "2" }));
    assert.strictEqual(byId.status.textContent, say("status.connected"));
    assert.strictEqual(byId.themeToggle.textContent, say("light"));
    assert.strictEqual(byId.editLayout.textContent, say("layout.edit"));
    assert(byId.consist.innerHTML.includes(say("consist.wagon", { number: 1 })));
    assert(byId.mpCards.innerHTML.includes(say("mp.mode")));
    const card = byId.peers.children[0];
    assert.strictEqual(card.title, say("peer.select"));
    assert.deepStrictEqual(card.querySelector(".peer-actions").children.map(item => item.textContent), [say("room.kick"), say("room.block")]);
    assert.strictEqual(byId.blocked.children[0].textContent, say("room.blocked"));
    for (const item of fixed) {
      if (item.dataset.text) assert.strictEqual(item.textContent, own[item.dataset.text]);
      if (item.dataset.title) assert.strictEqual(item.title, own[item.dataset.title]);
    }
  }
  assert.deepStrictEqual(failures, []);
  process.exit(0);
})().catch(error => { console.error(error); process.exit(1); });
'''
    )
