"""The live picture between the two mushrooms, see portal.py."""

import io
import json
import re
import time
from types import SimpleNamespace

import pytest
from fake_steam import Net

from bis_telemetry import portal as pt
from bis_telemetry.mp import MpClient, MpRelay
from bis_telemetry.peer_room import bounded

PRAHA, BRNO = pt.SIDES["praha"], pt.SIDES["brno"]


def image(kind: str = "JPEG", size: tuple[int, int] = (pt.WIDTH, pt.HEIGHT)) -> bytes:
    from PIL import Image

    file = io.BytesIO()
    Image.effect_noise(size, 12).convert("RGB").save(file, kind, quality=pt.QUALITY)
    return file.getvalue()


def wait_for(check) -> None:
    end = time.monotonic() + 8
    while not check():
        assert time.monotonic() < end, "it did not come"
        time.sleep(0.02)


def test_mushrooms_stand_where_the_files_say() -> None:
    lua = pt.SQUARE_DIR.parents[3] / "ue4ss" / "BisGhost" / "Scripts"
    for side, files, place in (("praha", pt.SQUARE_DIR / "kaprova", "street_place.lua"), ("brno", pt.MUSHROOM_DIR, "brno_place.lua")):
        x, y = re.search(r"center=\{x=([-\d.]+),y=([-\d.]+)", (files / "mista.lua").read_text(encoding="utf-8")).groups()
        ox, oy = re.search(r"origin = \{x = ([-\d.]+), y = ([-\d.]+)", (lua / place).read_text(encoding="utf-8")).groups()
        assert pt.SIDES[side] == pytest.approx((float(x) + float(ox), float(y) + float(oy)), abs=1)
    assert pt.side_at(*PRAHA) == "praha" and pt.side_at(BRNO[0] + 2900, BRNO[1]) == "brno"
    assert pt.side_at(0, 0) is None and pt.side_at(None, None) is None


def test_the_files_of_the_mushroom_in_brno_are_whole() -> None:
    pictures = {file.name for file in (pt.MUSHROOM_DIR / "pictures").iterdir()}
    looks = (pt.MUSHROOM_DIR / "materialy.lua").read_text(encoding="utf-8").replace(" ", "")
    for a, b, c, kind in re.findall(r"\{\"([^\"]*)\",\"([^\"]*)\",\"([^\"]*)\",\"(\w+)\"", looks):
        for name in (a, b, c)[:{"pevny": 3, "sviti": 1}.get(kind, 0)]:
            assert (name if "." in name else name + ".png") in pictures
    assert {"vypnuto.png", "bila.png", "n_ploche.png", "o_028_000.png"} <= pictures and (pt.MUSHROOM_DIR / "k002.bin").is_file()


def test_nobody_makes_pictures_without_somebody_to_look() -> None:
    desk = pt.PortalDesk()
    assert not desk.stand("adam", "praha", 0) and not desk.stand("eva", "praha", 0)
    assert desk.picture("adam", ["x"], 0) is None
    assert desk.stand("bara", "brno", 1) and desk.stand("adam", "praha", 1) == pt.PER_SECOND
    assert not desk.stand("eva", "praha", 1), "one camera on each side"
    assert desk.picture("adam", ["x"], 1) == ("praha", ["bara"])
    assert desk.picture("adam", ["x"], 1.05) is None, "too fast"
    assert desk.picture("eva", ["x"], 1) is None, "not the camera"
    assert not desk.stand("adam", "ostrava", 2) and desk.stand("eva", "praha", 2)
    desk.leave("bara")
    assert not desk.stand("eva", "praha", 2)


def test_silent_camera_lets_another_have_a_turn() -> None:
    desk, camera = pt.PortalDesk(), []
    for second in range(100):
        desk.stand("bara", "brno", second)
        camera.append([name for name in ("adam", "eva") if desk.stand(name, "praha", second)])
        if second > 50:
            desk.picture("eva", ["x"], second)
    assert camera[0] == ["adam"] and camera[44] == ["adam"] and camera[47] == ["eva"] and camera[99] == ["eva"]


def test_who_comes_later_gets_the_last_picture_once() -> None:
    desk = pt.PortalDesk()
    for name, side in (("adam", "praha"), ("bara", "brno"), ("adam", "praha")):
        desk.stand(name, side, 0)
    assert desk.live("adam", 0) and desk.last("bara", 0) is None
    assert desk.picture("adam", ["x"], 1)
    desk.stand("cyril", "brno", 2)
    assert desk.last("cyril", 2) == ("praha", ["x"]) and desk.last("cyril", 2) is None
    desk.stand("dana", "praha", 2)
    assert desk.last("dana", 2) is None, "not the picture of their own side"
    # Everybody went away over there: it is not live and nothing old is shown.
    desk.stand("emil", "brno", 9)
    assert not desk.live("emil", 9) and desk.last("emil", 9) is None


def test_many_lookers_get_fewer_pictures() -> None:
    desk = pt.PortalDesk()
    for number in range(30):
        desk.stand(f"b{number}", "brno", 0)
    assert desk.stand("adam", "praha", 0) == pt.LEAST_PER_SECOND
    desk = pt.PortalDesk()
    for number in range(6):
        desk.stand(f"b{number}", "brno", 0)
    assert desk.stand("adam", "praha", 0) == 1.5


def test_only_a_small_jpeg_is_taken() -> None:
    whole = image()
    pieces = pt.packed(whole)
    assert pt.unpacked(pieces) == whole and pt.jpeg_size(whole) == (pt.WIDTH, pt.HEIGHT)
    assert bounded({"picture": pieces}), "Steam would refuse it"
    assert pt.packed(image("PNG")) is None and pt.packed(b"\xff\xd8" + bytes(60_000)) is None
    assert pt.unpacked(pt.packed(image(size=(2000, 20)))) is None, "too wide"
    for bad in (None, "x", [], [""], [1], ["???"], ["x" * 5000], ["x"] * 13, ["AAAA"], pieces[:1]):
        assert pt.unpacked(bad) is None


def player(tmp_path, client, at):
    here = [at]
    return pt.PortalPost(lambda: here[0], client, tmp_path / client.player_id), here


def test_picture_goes_from_one_game_to_the_other(tmp_path) -> None:
    relay = MpRelay("127.0.0.1", 0)
    relay.start()
    clients = [MpClient("127.0.0.1", relay.port, name, name) for name in ("adam", "bara", "cyril")]
    posts = []
    try:
        for client, at in zip(clients, (PRAHA, BRNO, (0, 0))):
            client.start()
            wait_for(lambda: client.connected)
            posts.append(player(tmp_path, client, at))
        (adam, adam_at), (bara, _), (cyril, _) = posts

        def steps() -> None:
            for post, _ in posts:
                post.step(time.monotonic())

        steps()
        assert adam.for_game()["side"] == "praha" and cyril.for_game() is None
        wait_for(lambda: steps() or "take" in adam.for_game() and "take" in bara.for_game())
        assert adam.for_game()["take"] == {"width": pt.WIDTH, "height": pt.HEIGHT, "fps": 3.0}
        (tmp_path / "adam" / "out" / "00000001.png").write_bytes(image("PNG"))
        told = tmp_path / "bara" / "in" / "number.txt"
        wait_for(lambda: steps() or told.is_file())
        number, name = told.read_text().split()
        assert number == "1" and pt.jpeg_size((told.parent / name).read_bytes()) == (pt.WIDTH, pt.HEIGHT)
        assert not list((tmp_path / "adam" / "out").glob("*.png"))
        time.sleep(pt.FASTEST_S * 1.2)
        # The game may also write a JPEG; one that is not whole yet has no number.
        (tmp_path / "adam" / "out" / "draft.jpg").write_bytes(b"half")
        (tmp_path / "adam" / "out" / "00000002.jpg").write_bytes(image())
        wait_for(lambda: steps() or told.read_text().startswith("2 "))
        assert [file.name for file in (tmp_path / "adam" / "out").glob("*") if file.name != "small.jpg"] == ["draft.jpg"]
        assert clients[0].portal_picture()[1] is None and clients[2].portal_picture()[1] is None
        assert adam.for_game()["live"] is bara.for_game()["live"] is True
        # He goes away, and nobody makes pictures any more.
        adam_at[0] = (0, 0)
        steps()
        assert adam.for_game() is None
        bara._told = 0
        wait_for(lambda: steps() or "take" not in bara.for_game() and not bara.for_game()["live"])
    finally:
        for client in clients:
            client.stop()
        relay.stop()


def test_picture_that_cannot_be_made_small_stops_the_camera(tmp_path) -> None:
    def fail(source, target) -> None:
        raise OSError("no gdiplus")

    client = SimpleNamespace(player_id="adam", portal_camera=lambda: 3.0, portal_live=lambda: True, publish_portal=lambda side: None, portal_picture=lambda: (0, None))
    post, _ = player(tmp_path, client, PRAHA)
    post.step(1)
    post._make = fail
    (tmp_path / "adam" / "out" / "00000001.png").write_bytes(image("PNG"))
    assert "take" in post.for_game()
    post.step(2)
    assert "take" not in post.for_game() and post.for_game()["side"] == "praha"


def test_picture_goes_through_a_room_on_steam(monkeypatch) -> None:
    net = Net(monkeypatch)
    adam, bara, cyril = (net.player(name) for name in ("Adam", "Bara", "Cyril"))
    adam.open()
    for guest in (bara, cyril):
        guest.join(password="")
    net.until(lambda: all(one.inside() == {"Adam", "Bara", "Cyril"} for one in net.players))
    pieces = pt.packed(image())
    for camera, looker in ((bara, cyril), (adam, bara)):  # through the administrator and from them
        for one in net.players:
            one.client.publish_portal(None)
        net.run(1)
        before = looker.client.portal_picture()[0]
        camera.client.publish_portal("praha")
        looker.client.publish_portal("brno")
        net.run(0.5)
        camera.client.publish_portal("praha")
        net.until(lambda: camera.client.portal_camera() == 3.0)
        camera.client.publish_portal_picture(pieces)
        net.until(lambda: looker.client.portal_picture()[0] > before)
        assert looker.client.portal_picture()[1] == pieces


def test_what_the_game_is_told(monkeypatch) -> None:
    monkeypatch.delenv("BIS_PORTAL", raising=False)
    assert pt.portal(None)["brno"].endswith("/hrib/") and "side" not in pt.portal(None)
    post = SimpleNamespace(for_game=lambda: {"folder": "x/", "side": "brno"})
    assert set(pt.portal(post)) == {"brno", "folder", "side"} and json.dumps(pt.portal(post))
    monkeypatch.setenv("BIS_PORTAL", "0")
    assert pt.portal(None) is None
