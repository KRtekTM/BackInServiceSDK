import json

import pytest

from bis_telemetry import extra, place


@pytest.fixture
def release(monkeypatch, tmp_path):
    """An unpacked release with its data packed in one file."""
    monkeypatch.setenv("BIS_SDK_HOME", str(tmp_path / "home"))
    source, root = tmp_path / "source", tmp_path / "release"
    (source / "sounds").mkdir(parents=True)
    (root / "src" / "bis_telemetry").mkdir(parents=True)
    (source / "dily.lua").write_text("return {}", encoding="utf-8")
    (source / "sounds" / "a.bin").write_bytes(bytes(range(256)) * 4000)
    extra.pack(source, root)
    return root


def _folder(root):
    return place.home() / "extra" / extra.wanted(root / "src" / "bis_telemetry")


def test_installation_unpacks_the_data_without_the_internet(release, tmp_path, monkeypatch) -> None:
    monkeypatch.setattr("urllib.request.urlopen", lambda *_a, **_k: pytest.fail("nothing is downloaded"))
    assert not extra.there(release)
    extra.bring(release)
    assert extra.there(release) and extra.content_id(_folder(release)) == _folder(release).name == extra.content_id(tmp_path / "source")
    (release / extra.PACKED).unlink()
    extra.bring(release)  # what is there already needs no package
    assert [item.name for item in (place.home() / "extra").iterdir()] == [_folder(release).name]


@pytest.mark.parametrize("damage", ["missing", "nonsense", "other"])
def test_incomplete_release_is_refused(release, tmp_path, damage) -> None:
    package = release / extra.PACKED
    if damage == "missing":
        package.unlink()
    elif damage == "nonsense":
        package.write_bytes(b"nonsense")
    else:
        manifest = release / "src" / "bis_telemetry" / extra.MANIFEST
        manifest.write_text(json.dumps({"id": "0" * 32}), encoding="utf-8")
    with pytest.raises(RuntimeError, match="není celý"):
        extra.bring(release)
    assert not extra.there(release) and list((place.home() / "extra").iterdir()) == []


def test_only_data_of_stored_versions_stay(release) -> None:
    extra.bring(release)
    older, forgotten = "a" * 32, "b" * 32
    for version, name in (("25714832.0.1.1", older), ("25714832.0.1.2", _folder(release).name)):
        package = place.version_dir(version) / "src" / "bis_telemetry"
        package.mkdir(parents=True)
        (package / extra.MANIFEST).write_text(json.dumps({"id": name}), encoding="utf-8")
    shelf = place.home() / "extra"
    for name in (older, forgotten, forgotten + ".new"):
        (shelf / name).mkdir()
    extra.clean_up()
    assert {item.name for item in shelf.iterdir()} == {older, _folder(release).name}


def test_name_in_the_package_is_not_a_path(tmp_path) -> None:
    for text in ('{"id": "../../x"}', '{"id": 5}', "[]", "nonsense"):
        (tmp_path / "extra.json").write_text(text, encoding="utf-8")
        assert extra.wanted(tmp_path) is None
    assert extra.wanted() is None, "a working copy has the data among its files"
