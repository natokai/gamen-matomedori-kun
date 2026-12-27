"""PDFにする（DSN-0083）。"""

import struct
import zlib
from collections.abc import Callable, Sequence
from dataclasses import dataclass
from pathlib import Path

import pikepdf
from pikepdf import Name

from domain.failure import Failure
from domain.text import Line
from infrastructure.pdf_text import add_font, text_commands

POINTS_PER_PIXEL = 0.5  # 1インチに144画素。画質には影響しない、紙の上での大きさ
PART = 50  # これだけの枚数ごとにファイルへ書き、全部の画像を一度にメモリへ置かない（DSN-0085）


class PdfExporter:
    def __init__(self, text_of: Callable[[Path], list[Line] | None]) -> None:
        self._text_of = text_of  # 読み取っていなければ None
        self.without_text = 0  # 文字を重ねられなかったページ

    def write(self, images: Sequence[Path], folder: Path, name: str, on_page: Callable[[], None]) -> None:
        parts: list[Path] = []
        for start in range(0, len(images), PART):
            part = folder / f"{start}.pdf.tmp"
            with pikepdf.new() as pdf:
                font = add_font(pdf)
                for path in images[start : start + PART]:
                    self._add(pdf, _read_png(path), font)
                    on_page()
                pdf.save(part)
            parts.append(part)
        _join(parts, folder / f"{name}.pdf")
        for part in parts:
            part.unlink()

    def _add(self, pdf: pikepdf.Pdf, png: _Png, font: pikepdf.Object) -> None:
        image = pikepdf.Stream(pdf, png.data)
        image.stream_dict = pikepdf.Dictionary(
            Type=Name.XObject,
            Subtype=Name.Image,
            Width=png.width,
            Height=png.height,
            ColorSpace=Name.DeviceRGB,
            BitsPerComponent=8,
            Filter=Name.FlateDecode,
            DecodeParms=pikepdf.Dictionary(Predictor=15, Colors=3, BitsPerComponent=8, Columns=png.width),
        )
        width, height = png.width * POINTS_PER_PIXEL, png.height * POINTS_PER_PIXEL
        page = pdf.add_blank_page(page_size=(width, height))
        page.Resources = pikepdf.Dictionary(XObject=pikepdf.Dictionary(Im=pdf.make_indirect(image)))
        contents = f"q {width} 0 0 {height} 0 0 cm /Im Do Q"
        lines = self._text_of(png.path)
        if lines is None:
            self.without_text += 1
        elif lines:
            page.Resources.Font = pikepdf.Dictionary(Tx=font)
            contents += "\n" + text_commands(lines, height, POINTS_PER_PIXEL)
        page.Contents = pikepdf.Stream(pdf, contents.encode())


@dataclass(frozen=True)
class _Png:
    width: int
    height: int
    data: bytes  # 圧縮されたままの画素。PDFは同じ形をそのまま読めるので、画質は変わらない
    path: Path


def _read_png(path: Path) -> _Png:
    """このアプリが保存した形（8ビットのカラー）のPNGを読む。壊れていれば、壊れたPDFを作らずに伝える。"""
    raw = path.read_bytes()
    position, width, height, data = 8, 0, 0, []
    while position < len(raw):
        (length,) = struct.unpack_from(">I", raw, position)
        kind = raw[position + 4 : position + 8]
        body = raw[position + 8 : position + 8 + length]
        if raw[position + 8 + length : position + 12 + length] != struct.pack(">I", zlib.crc32(kind + body)):
            raise Failure("export_failed")
        if kind == b"IHDR":
            width, height, *form = struct.unpack(">IIBBBBB", body)
            if form != [8, 2, 0, 0, 0]:
                raise Failure("export_failed")
        elif kind == b"IDAT":
            data.append(body)
        position += 12 + length
    return _Png(width, height, b"".join(data), path)


def _join(parts: Sequence[Path], target: Path) -> None:
    opened: list[pikepdf.Pdf] = []
    try:
        with pikepdf.new() as pdf:
            for part in parts:
                source = pikepdf.open(part)
                opened.append(source)  # 画像は、書くときに元のファイルから読まれる
                pdf.pages.extend(source.pages)
            pdf.save(target)
    finally:
        for source in opened:
            source.close()
