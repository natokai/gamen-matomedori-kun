from pathlib import Path

import pytest

from domain.failure import Failure
from infrastructure.saved import SavedStore, latest_pdf


def _saved(root: Path, name: str, *images: str) -> None:
    folder = root / name / "画像"
    folder.mkdir(parents=True)
    for image in images:
        (folder / image).write_bytes(b"png")


def test_only_what_the_app_saved_is_listed_newest_first(tmp_path: Path) -> None:
    _saved(tmp_path, "2026-12-24_090000", "002.png", "001.png", "メモ.txt")
    _saved(tmp_path, "2026-12-25_100000_2", "0999.png", "1000.png", "0001.png")
    _saved(tmp_path, "2026-12-26_100000")
    _saved(tmp_path, "2026-12-26_110000.書き出し中", "001.png")
    _saved(tmp_path, "旅行の写真", "001.png")
    (tmp_path / "2026-12-27_100000").write_text("フォルダではない", "utf-8")
    assert [(saved.name, saved.images) for saved in SavedStore(tmp_path, chosen=True).all()] == [
        ("2026-12-25_100000_2", ["0001.png", "0999.png", "1000.png"]),
        ("2026-12-24_090000", ["001.png", "002.png"]),
    ]


def test_only_the_pdf_named_by_the_app_is_told(tmp_path: Path) -> None:
    _saved(tmp_path, "2026-12-25_100000", "001.png")
    _saved(tmp_path, "2026-12-24_090000")
    (tmp_path / "2026-12-25_100000" / "別の名前.pdf").write_bytes(b"pdf")
    (tmp_path / "2026-12-24_090000" / "2026-12-24_090000.pdf").write_bytes(b"pdf")
    saved = SavedStore(tmp_path, chosen=True).all()
    assert [(s.name, s.images, s.pdf) for s in saved] == [
        ("2026-12-25_100000", ["001.png"], False),
        ("2026-12-24_090000", [], True),
    ]


def test_missing_folder_is_told_only_when_the_user_chose_it(tmp_path: Path) -> None:
    missing = tmp_path / "抜いたUSB"
    assert SavedStore(missing, chosen=False).all() == []
    with pytest.raises(Failure) as caught:
        SavedStore(missing, chosen=True).all()
    assert (caught.value.name, caught.value.detail) == ("export_folder_unavailable", {"folder": str(missing)})


def test_nothing_outside_the_folder_can_be_named(tmp_path: Path) -> None:
    store = SavedStore(tmp_path, chosen=True)
    for outside in ("..", "旅行", "2026-12-25_100000/..", str(tmp_path)):
        with pytest.raises(Failure, match="invalid_args"):
            store.open(outside)
        with pytest.raises(Failure, match="invalid_args"):
            store.named_image("2026-12-25_100000", outside)
    with pytest.raises(Failure, match="saved_missing"):
        store.open("2026-12-25_100000")


def test_the_newest_pdf_of_the_capture_is_told(tmp_path: Path) -> None:
    id = "2026-12-25_100000"
    for name in (id, f"{id}_2", f"{id}_10", f"{id}_11", "2026-12-25_100001"):
        _saved(tmp_path, name, "001.png")
    saved = SavedStore(tmp_path, chosen=True)
    assert latest_pdf(id, saved.all()) is None, "画像だけでは、PDFがあるとしない"
    for name in (id, f"{id}_2", f"{id}_10"):
        (tmp_path / name / f"{name}.pdf").write_bytes(b"pdf")
    assert latest_pdf(id, saved.all()) == f"{id}_10"
    assert latest_pdf("2026-12-25_100001", saved.all()) is None
