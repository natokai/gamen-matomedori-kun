import zlib
from collections.abc import Callable, Sequence
from pathlib import Path
from typing import cast

import cv2
import numpy as np
import pikepdf
import pytest
from numpy.typing import NDArray

from application.export import Format, export
from domain.failure import Failure
from domain.text import Line
from infrastructure import pdf_exporter
from infrastructure.image_exporter import ImageExporter
from infrastructure.pdf_exporter import PdfExporter
from tests.fakes import picture

ID = "2026-12-25_100000"


def photo(seed: int) -> NDArray[np.uint8]:
    """写真のように、なめらかに変わる画像。"""
    noise = np.random.default_rng(seed).integers(0, 255, (12, 16, 3), dtype=np.uint8)
    return np.asarray(cv2.resize(noise, (640, 480), interpolation=cv2.INTER_CUBIC), dtype=np.uint8)


@pytest.fixture
def images(tmp_path: Path) -> list[Path]:
    """並べた順に、3番、1番、2番の画像。"""
    paths = []
    for number, image in ((3, picture(3)[:, :, :3]), (1, photo(1)), (2, picture(2)[:, :, :3])):
        path = tmp_path / "履歴" / f"{number:04}.png"
        path.parent.mkdir(exist_ok=True)
        path.write_bytes(cv2.imencode(".png", image)[1].tobytes())
        paths.append(path)
    return paths


@pytest.fixture
def root(tmp_path: Path) -> Path:
    folder = tmp_path / "書き出し先"
    folder.mkdir()
    (folder / "ほかのファイル.txt").write_text("消さない", "utf-8")
    return folder


def text_of(path: Path) -> list[Line] | None:
    """3番は、横書き、傾いた行、縦書き。1番は文字なし。2番はまだ読み取っていない。"""
    if path.name == "0003.png":
        return [
            Line("認証の基礎 OAuth", ((100, 40), (340, 40), (340, 80), (100, 80))),
            Line("ななめ", ((100, 200), (180, 260), (156, 292), (76, 232))),
            Line("古い町", ((500, 100), (540, 100), (540, 220), (500, 220)), vertical=True),
        ]
    return [] if path.name == "0001.png" else None


def formats() -> list[Format]:
    return [PdfExporter(text_of), ImageExporter()]


def pixels(path: Path) -> NDArray[np.uint8]:
    return np.asarray(cv2.imdecode(np.frombuffer(path.read_bytes(), np.uint8), cv2.IMREAD_COLOR), dtype=np.uint8)


def pdf_pixels(pdf: pikepdf.Pdf) -> list[NDArray[np.uint8]]:
    found = []
    for page in pdf.pages:
        image = pikepdf.PdfImage(cast(pikepdf.Stream, page.Resources.XObject.Im)).as_pil_image().convert("RGB")
        found.append(np.asarray(image)[:, :, ::-1])
    return found


def test_writes_pdf_and_images_in_the_arranged_order(images: list[Path], root: Path) -> None:
    before = [path.read_bytes() for path in images]
    seen: list[tuple[int, int]] = []
    folder = export(ID, images, formats(), root, lambda done, total: seen.append((done, total)))
    assert folder == root / ID
    assert sorted(p.relative_to(folder).as_posix() for p in folder.rglob("*") if p.is_file()) == [
        f"{ID}.pdf", "画像/001.png", "画像/002.png", "画像/003.png",
    ]  # fmt: skip
    assert [(folder / "画像" / f"00{n}.png").read_bytes() for n in (1, 2, 3)] == before
    with pikepdf.open(folder / f"{ID}.pdf") as pdf:
        assert pdf.check_pdf_syntax() == []
        for shown, path in zip(pdf_pixels(pdf), images, strict=True):
            assert np.array_equal(shown, pixels(path)), "1画素も変わらない"
    assert [path.read_bytes() for path in images] == before
    assert seen[-1] == (3, 3)


def test_exporting_again_does_not_replace_the_former_one(images: list[Path], root: Path) -> None:
    first = export(ID, images, formats(), root, lambda *_: None)
    before = (first / f"{ID}.pdf").read_bytes()
    second = export(ID, images[:1], formats(), root, lambda *_: None)
    assert second.name == f"{ID}_2"
    assert (first / f"{ID}.pdf").read_bytes() == before


def test_read_text_is_laid_over_the_picture_without_being_seen(images: list[Path], root: Path) -> None:
    pdf_format = PdfExporter(text_of)
    folder = export(ID, images, [pdf_format], root, lambda *_: None)
    assert pdf_format.without_text == 1
    with pikepdf.open(folder / f"{ID}.pdf") as pdf:
        assert ["/Font" in page.Resources for page in pdf.pages] == [True, False, False]
        shown = [(str(i.operator), list(i.operands)) for i in pikepdf.parse_content_stream(pdf.pages[0])]
        assert [args for op, args in shown if op == "Tr"] == [[3]], "見えない文字にする"
        texts = [bytes(args[0]).decode("utf-16-be") for op, args in shown if op == "Tj"]
        assert texts == ["認証の基礎 OAuth", "ななめ", "古い町"]
        places = [[float(value) for value in args] for op, args in shown if op == "Tm"]
        for place, expected in zip(places, [(1, 0, 50, 203), (0.8, -0.6, 39.8, 126.4), (0, -1, 253, 190)], strict=True):
            assert (*place[:2], *place[4:]) == pytest.approx(expected, abs=0.6)


def test_many_pages_are_split_joined_and_numbered(
    images: list[Path], root: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(pdf_exporter, "PART", 4)
    many = [images[n % 3] for n in range(1000)]
    folder = export(ID, many, formats(), root, lambda *_: None)
    names = sorted(path.name for path in (folder / "画像").iterdir())
    assert (names[0], names[-1], len(names)) == ("0001.png", "1000.png", 1000)
    with pikepdf.open(folder / f"{ID}.pdf") as pdf:
        assert len(pdf.pages) == 1000
        for index in (0, 3, 4, 998, 999):
            data = pdf.pages[index].Resources.XObject.Im.read_raw_bytes()
            assert zlib.crc32(data) == zlib.crc32(pdf_exporter._read_png(many[index]).data)
    assert not list(folder.glob("*.tmp"))


class Broken:
    def write(self, images: Sequence[Path], folder: Path, name: str, on_page: Callable[[], None]) -> None:
        (folder / "途中.pdf").write_bytes(b"x")
        raise OSError("空きがない")


def test_failure_removes_only_our_own_partial_folder(images: list[Path], root: Path) -> None:
    with pytest.raises(Failure, match="export_failed"):
        export(ID, images, [ImageExporter(), Broken()], root, lambda *_: None)
    assert [path.name for path in root.iterdir()] == ["ほかのファイル.txt"]
    assert all(path.exists() for path in images)


def test_damaged_image_stops_the_export_instead_of_making_a_damaged_pdf(images: list[Path], root: Path) -> None:
    raw = bytearray(images[1].read_bytes())
    raw[len(raw) // 2] ^= 0xFF
    images[1].write_bytes(raw)
    with pytest.raises(Failure, match="export_failed"):
        export(ID, images, formats(), root, lambda *_: None)


def test_missing_folder_is_reported_and_not_created(images: list[Path], tmp_path: Path) -> None:
    missing = tmp_path / "抜いたUSB"
    with pytest.raises(Failure, match="export_folder_unavailable") as caught:
        export(ID, images, formats(), missing, lambda *_: None)
    assert caught.value.detail == {"folder": str(missing)}
    assert not missing.exists()


def test_leftover_of_a_crashed_export_does_not_get_in_the_way(images: list[Path], root: Path) -> None:
    left = root / f"{ID}.書き出し中"
    left.mkdir()
    (left / "0.pdf.tmp").write_bytes(b"x")
    folder = export(ID, images, formats(), root, lambda *_: None)
    assert not left.exists()
    assert not (folder / "0.pdf.tmp").exists()
