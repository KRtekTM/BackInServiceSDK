"""Compact network form of multiplayer states.

Inside the SDK a peer state names every field and keeps several coordinate
variants. On the wire each vehicle has one pose, ``[x, y, z, pitch, yaw,
roll]``, unknown values are left out, and an update between two full states
lists only what differs from the last full one.
"""

from __future__ import annotations

import math
from typing import Any

from .mapdata import world_to_lonlat

WIRE_VERSION = 3
_NESTED = ("train", "consist", "player_avatar")
_POSE_KEYS = frozenset(
    ("position", "world_position", "rotation", "render_position", "render_rotation", "map_lon", "map_lat")
)


def _number(value: Any) -> bool:
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)


def _point(value: Any) -> dict[str, Any] | None:
    return value if isinstance(value, dict) and _number(value.get("x")) and _number(value.get("y")) else None


def _pack_entity(entity: Any) -> dict[str, Any]:
    if not isinstance(entity, dict):
        return {}
    packed = {
        key: round(value, 2) if isinstance(value, float) else value
        for key, value in entity.items()
        if key not in _POSE_KEYS
    }
    position = _point(entity.get("render_position")) or _point(entity.get("world_position"))
    if position is not None:
        rotation = entity.get("render_rotation") or {}
        if not _number(rotation.get("y")):
            rotation = entity.get("rotation") or {}
        z = position.get("z")
        pose = [round(position["x"], 1), round(position["y"], 1), round(z, 1) if _number(z) else None]
        if _number(rotation.get("y")):
            pose += [round(rotation[axis], 3) if _number(rotation.get(axis)) else 0 for axis in ("x", "y", "z")]
        packed["pose"] = pose
    else:
        packed["pose"] = None
    return packed


def pack_state(state: dict[str, Any]) -> dict[str, Any]:
    packed = {key: value for key, value in state.items() if key not in _NESTED}
    packed["train"] = _pack_entity(state.get("train"))
    world = _point((state.get("train") or {}).get("world_position"))
    if world is not None:
        # The map follows this point; it is not always the rendered body.
        packed["train"]["at"] = [round(world["x"], 1), round(world["y"], 1),
                                 round(world["z"], 1) if _number(world.get("z")) else None]
    packed["consist"] = [_pack_entity(car) for car in state.get("consist") or []]
    if state.get("player_avatar"):
        packed["player_avatar"] = _pack_entity(state["player_avatar"])
    return packed


class StatePacker:
    """Packs the states one client sends, in the order they are sent."""

    def __init__(self) -> None:
        self._base: dict[str, Any] | None = None
        self._changed: set[tuple[Any, ...]] = set()

    def _difference(self, path: tuple[Any, ...], base: Any, values: dict[str, Any]) -> dict[str, Any]:
        base = base if isinstance(base, dict) else {}
        result = {}
        for key, value in values.items():
            mark = (*path, key)
            # Once sent, a field stays in every later update: the receiver may
            # hold any earlier update of this full state.
            if mark in self._changed or key not in base or base[key] != value:
                self._changed.add(mark)
                result[key] = value
        return result

    def pack(self, state: dict[str, Any]) -> dict[str, Any]:
        packed = pack_state(state)
        if not state.get("dynamic"):
            self._base, self._changed = packed, set()
            return {
                **packed,
                "train": _known(packed["train"]),
                "consist": [_known(car) for car in packed["consist"]],
                **({"player_avatar": _known(packed["player_avatar"])} if "player_avatar" in packed else {}),
            }
        base = self._base or {}
        always = {"type", "seq", "dynamic", "timestamp_ms", "avatar_timestamp_ms"}
        top = {key: value for key, value in packed.items() if key not in _NESTED}
        update = {key: top[key] for key in always if key in top}
        update.update(self._difference((), base, {key: value for key, value in top.items() if key not in always}))
        train = self._difference(("train",), base.get("train"), packed["train"])
        if train:
            update["train"] = train
        base_cars = base.get("consist") or []
        cars = [
            self._difference(("car", index), base_cars[index] if index < len(base_cars) else None, car)
            for index, car in enumerate(packed["consist"])
        ]
        if any(cars):
            update["consist"] = cars
        if "player_avatar" in packed:
            avatar = self._difference(("avatar",), base.get("player_avatar"), packed["player_avatar"])
            if avatar:
                update["player_avatar"] = avatar
        return update


def _known(values: dict[str, Any]) -> dict[str, Any]:
    return {key: value for key, value in values.items() if value is not None}


def _vector(values: list[Any]) -> dict[str, Any]:
    return dict(zip("xyz", values))


def _expand_entity(entity: Any) -> Any:
    if not isinstance(entity, dict) or not ("pose" in entity or "at" in entity):
        return entity
    result = {key: value for key, value in entity.items() if key not in ("pose", "at")}
    if "pose" in entity:
        pose = entity["pose"]
        if isinstance(pose, list) and len(pose) in (3, 6):
            result["world_position"] = result["render_position"] = _vector(pose[:3])
            if len(pose) == 6:
                result["rotation"] = result["render_rotation"] = _vector(pose[3:])
        else:
            result["world_position"] = result["render_position"] = _vector([None, None, None])
    at = entity.get("at")
    if isinstance(at, list) and len(at) == 3:
        result["world_position"] = _vector(at)
    return result


def expand_state(message: dict[str, Any]) -> dict[str, Any]:
    """Named fields again. States from older versions pass through unchanged."""
    result = dict(message)
    for key in ("train", "player_avatar"):
        if key in result:
            result[key] = _expand_entity(result[key])
    if isinstance(result.get("consist"), list):
        result["consist"] = [_expand_entity(car) for car in result["consist"]]
    return result


def with_map_coordinates(state: dict[str, Any]) -> dict[str, Any]:
    """Adds longitude and latitude, which are not sent, for the dashboard."""

    def located(entity: Any) -> Any:
        if not isinstance(entity, dict) or entity.get("map_lon") is not None:
            return entity
        point = _point(entity.get("world_position"))
        mapped = world_to_lonlat(point["x"], point["y"]) if point else None
        return {**entity, "map_lon": mapped[0], "map_lat": mapped[1]} if mapped else entity

    return {**state, "train": located(state.get("train") or {}),
            "consist": [located(car) for car in state.get("consist") or []]}
