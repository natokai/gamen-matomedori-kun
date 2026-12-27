"""PDFのページに重ねる、見えない文字（DSN-0087）。"""

import math
import struct
from collections.abc import Sequence

import pikepdf
from pikepdf import Array, Dictionary, Name

from domain.text import Line

WIDE, NARROW = 1000, 500  # 全角と半角の幅
_NARROW_CODES = ((0x20, 0x7E), (0xFF61, 0xFF9F))


def text_commands(lines: Sequence[Line], page_height: float, scale: float) -> str:
    """1行ずつ、画像の中の文字に重なる場所、向き、長さで置く。scale は、画像の1画素の紙の上での大きさ。"""
    commands = ["BT 3 Tr"]  # 3: 見えない文字
    for line in lines:
        a, b, _, d = line.corners
        along, across = ((a, d), (b, a)) if line.vertical else ((a, b), (d, a))  # 書き進む向きと、文字の下から上
        length, height = math.dist(*along) * scale, math.dist(*across) * scale
        codes = line.text.encode("utf-16-be")
        natural = sum(_width(code) for (code,) in struct.iter_unpack(">H", codes)) / 1000
        if not (length and height and natural):
            continue
        cos = (along[1][0] - along[0][0]) * scale / length
        sin = -(along[1][1] - along[0][1]) * scale / length  # 画像は下向き、PDFは上向き
        start = a if line.vertical else d
        x, y = start[0] * scale, page_height - start[1] * scale
        size = height * 0.8  # 文字を囲む四角には、少し余白がある
        x, y = x - sin * height * 0.15, y + cos * height * 0.15
        commands.append(
            f"/Tx {size:.2f} Tf {100 * length / (natural * size):.2f} Tz "
            f"{cos:.5f} {sin:.5f} {-sin:.5f} {cos:.5f} {x:.2f} {y:.2f} Tm <{codes.hex()}> Tj"
        )
    return "\n".join([*commands, "ET"])


def add_font(pdf: pikepdf.Pdf) -> pikepdf.Object:
    """形のない文字だけのフォント。文字の番号はUnicodeと同じにし、検索とコピーに使えるようにする。"""
    glyphs = b"".join(struct.pack(">H", 2 if _width(code) == NARROW else 1) for code in range(0x10000))
    descriptor = Dictionary(
        Type=Name.FontDescriptor,
        FontName=Name.NoShape,
        Flags=4,
        FontBBox=Array([0, 0, WIDE, WIDE]),
        ItalicAngle=0,
        Ascent=WIDE,
        Descent=0,
        CapHeight=WIDE,
        StemV=80,
        FontFile2=pdf.make_indirect(pikepdf.Stream(pdf, _true_type())),
    )
    inside = Dictionary(
        Type=Name.Font,
        Subtype=Name.CIDFontType2,
        BaseFont=Name.NoShape,
        CIDSystemInfo=Dictionary(Registry=pikepdf.String("Adobe"), Ordering=pikepdf.String("Identity"), Supplement=0),
        FontDescriptor=pdf.make_indirect(descriptor),
        DW=WIDE,
        W=Array([value for first, last in _NARROW_CODES for value in (first, last, NARROW)]),
        CIDToGIDMap=pdf.make_indirect(pikepdf.Stream(pdf, glyphs)),
    )
    return pdf.make_indirect(
        Dictionary(
            Type=Name.Font,
            Subtype=Name.Type0,
            BaseFont=Name.NoShape,
            Encoding=Name("/Identity-H"),
            DescendantFonts=Array([pdf.make_indirect(inside)]),
            ToUnicode=pdf.make_indirect(pikepdf.Stream(pdf, _to_unicode())),
        )
    )


def _width(code: int) -> int:
    return NARROW if any(first <= code <= last for first, last in _NARROW_CODES) else WIDE


def _to_unicode() -> bytes:
    rows = [f"<{high:02X}00> <{high:02X}FF> <{high:02X}00>" for high in range(256)]
    groups = [rows[start : start + 100] for start in range(0, len(rows), 100)]  # 1組は100行まで
    ranges = "\n".join(f"{len(group)} beginbfrange\n" + "\n".join(group) + "\nendbfrange" for group in groups)
    return (
        "/CIDInit /ProcSet findresource begin\n12 dict begin\nbegincmap\n"
        "/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def\n"
        "/CMapName /Adobe-Identity-UCS def\n/CMapType 2 def\n"
        f"1 begincodespacerange\n<0000> <FFFF>\nendcodespacerange\n{ranges}\n"
        "endcmap\nCMapName currentdict /CMap defineresource pop\nend\nend\n"
    ).encode()


def _true_type() -> bytes:
    """空の形を3つ持つ、最小のTrueTypeフォント。"""
    tables = {
        b"glyf": b"\0\0\0\0",
        b"head": struct.pack(
            ">IIIIHHqqhhhhHHhhh", 0x10000, 0x10000, 0, 0x5F0F3CF5, 0, WIDE, 0, 0, 0, 0, WIDE, WIDE, 0, 8, 2, 0, 0
        ),
        b"hhea": struct.pack(">IhhhHhhhhhhhhhhhH", 0x10000, WIDE, 0, 0, WIDE, 0, 0, 0, 1, *(0,) * 7, 3),
        b"hmtx": struct.pack(">HhHhHh", WIDE, 0, WIDE, 0, NARROW, 0),
        b"loca": struct.pack(">4H", 0, 0, 0, 0),
        b"maxp": struct.pack(">I14H", 0x10000, 3, 0, 0, 0, 0, 1, *(0,) * 8),
    }
    offset = 12 + 16 * len(tables)
    directory, body = struct.pack(">IHHHH", 0x10000, len(tables), 64, 2, 32), b""
    for name, data in tables.items():
        padded = data + b"\0" * (-len(data) % 4)
        total = sum(value for (value,) in struct.iter_unpack(">I", padded)) & 0xFFFFFFFF
        directory += struct.pack(">4sIII", name, total, offset + len(body), len(data))
        body += padded
    return directory + body
