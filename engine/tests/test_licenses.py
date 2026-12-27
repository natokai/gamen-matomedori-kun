"""配る形に、利用条件の文の漏れがあれば止まることを確かめる（DSN-0170）。"""

from pathlib import Path

import pytest

import licenses

RECORD = "sample/__init__.py,,\nsample-1.0.dist-info/METADATA,,\nsample-1.0.dist-info/RECORD,,\n"


@pytest.fixture
def app(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
    """部品が1つだけの、小さな配る形。元のフォルダにだけ、利用条件の文がある。"""
    monkeypatch.setattr(licenses, "REVIEWED", {"sample 1.0": ["nanobind.txt"]})
    monkeypatch.setattr(licenses, "FILES", {"Python": ["python/python.exe", "python/Lib/**/*"]})
    app = tmp_path / "app"
    for site in (original(tmp_path), bundled(app)):
        info = site / "sample-1.0.dist-info"
        info.mkdir(parents=True)
        (site / "sample").mkdir()
        (site / "sample" / "__init__.py").touch()
        (info / "RECORD").write_text(RECORD, "utf-8")
        (info / "METADATA").write_text(
            "Name: sample\nVersion: 1.0\nLicense: MIT\nLicense-File: LICENSE\nLicense-File: include/COPYING\n", "utf-8"
        )
    texts = original(tmp_path) / "sample-1.0.dist-info" / "licenses"
    (texts / "include").mkdir(parents=True)
    (texts / "LICENSE").write_text("部品の文", "utf-8")
    (texts / "include" / "COPYING").write_text("奥にある文", "utf-8")
    (app / "python" / "python.exe").touch()
    (app / "python" / "Lib" / "os.py").touch()
    return app


def original(root: Path) -> Path:
    return root / "original"


def bundled(app: Path) -> Path:
    return app / "python" / "Lib" / "site-packages"


def test_collects_every_text_including_the_parts_built_in(app: Path, tmp_path: Path) -> None:
    licenses.check_files(app, app / "ライセンス.txt")
    ((name, body),) = licenses.packages(original(tmp_path), bundled(app))
    assert name == "sample 1.0"
    assert "部品の文" in body
    assert "奥にある文" in body, "コピーで欠けても、元のフォルダから読む"
    assert "Wenzel Jakob" in body, "中に組み込まれたもの"


def test_tells_where_to_get_the_source(app: Path, tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(licenses, "SOURCES", {"sample 1.0": "ソース: https://example.com/"})
    ((_, body),) = licenses.packages(original(tmp_path), bundled(app))
    assert "ソース: https://example.com/" in body


def test_sources_are_for_the_parts_and_versions_in_use() -> None:
    assert licenses.SOURCES.keys() <= licenses.REVIEWED.keys() | {licenses.FLUTTER}


def test_lists_every_microsoft_file_including_the_renamed(app: Path) -> None:
    (app / "msvcp140.dll").touch()
    (bundled(app) / "sample" / "msvcp140-0a1b.dll").touch()
    _, body = licenses.microsoft(app)
    assert body.startswith("msvcp140-0a1b.dll、msvcp140.dll\n")


@pytest.mark.parametrize("name", ["LICENSE", "include/COPYING"])
def test_stops_when_a_listed_text_is_missing(app: Path, tmp_path: Path, name: str) -> None:
    (original(tmp_path) / "sample-1.0.dist-info" / "licenses" / name).unlink()
    with pytest.raises(SystemExit, match="見つかりません"):
        licenses.packages(original(tmp_path), bundled(app))


@pytest.mark.parametrize("reviewed", [{}, {"sample 0.9": []}])
def test_stops_at_a_part_or_version_not_reviewed(
    app: Path, tmp_path: Path, monkeypatch: pytest.MonkeyPatch, reviewed: dict[str, list[str]]
) -> None:
    monkeypatch.setattr(licenses, "REVIEWED", reviewed)
    with pytest.raises(SystemExit, match=r"sample 1\.0 の利用条件は、まだ調べていません"):
        licenses.packages(original(tmp_path), bundled(app))


def test_stops_when_a_part_is_missing(app: Path, tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(licenses, "REVIEWED", {"sample 1.0": [], "other 2.0": []})
    with pytest.raises(SystemExit, match=r"other 2\.0"):
        licenses.packages(original(tmp_path), bundled(app))


@pytest.mark.parametrize(
    "name", ["new.dll", "python/new.dll", "python/Lib/new.pyd", "python/Lib/site-packages/new/__init__.py"]
)
def test_stops_at_a_file_of_an_unknown_part(app: Path, name: str) -> None:
    (app / name).parent.mkdir(exist_ok=True)
    (app / name).touch()
    with pytest.raises(SystemExit, match=name):
        licenses.check_files(app, app / "ライセンス.txt")


def test_every_text_taken_from_the_source_is_used() -> None:
    used = {name for names in licenses.REVIEWED.values() for name in names} | {"HACL.txt", "MaterialIcons.txt"}
    assert {path.name for path in licenses.EXTRA.iterdir()} == used


def test_reviewed_parts_match_the_list_to_bundle() -> None:
    lines = (licenses.ROOT / "engine" / "requirements.txt").read_text("utf-8").splitlines()
    listed = {line.split(" ")[0].replace("==", " ") for line in lines if not line.startswith("#")}
    assert licenses.REVIEWED.keys() == listed
