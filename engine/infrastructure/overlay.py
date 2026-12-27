"""範囲を選ぶ操作と、範囲を示す枠。どの窓も撮影に写さない（DSN-0047、DSN-0049、DSN-0079）。"""

import tkinter as tk
from collections.abc import Callable
from typing import Any

from domain.failure import Failure
from domain.region import MIN_SIZE, Monitor, Place, Region
from infrastructure.windows import bring_to_front, hide_from_capture, pass_through, top_window

_BLUE, _SHADE, _LIGHT = "#1a73e8", "#101418", "#ffffff"
_FONT = "Yu Gothic UI"
_STEP = 20
_CTRL, _SHIFT = 0x4, 0x1
_ARROWS = {"Left": (-1, 0), "Right": (1, 0), "Up": (0, -1), "Down": (0, 1)}


class RegionPicker:
    """マウスでもキーボードでも、1枚のモニターの中で範囲を選ぶ。枠のない状態から始める。"""

    def __init__(
        self,
        root: tk.Tk,
        monitors: list[Monitor],
        on_done: Callable[[Place | None], None],
        on_blocked: Callable[[], None],
    ) -> None:
        self._on_done = on_done
        self.blocked = on_blocked
        self._sheets = [_Sheet(self, root, monitor) for monitor in monitors]
        self.activate(self._sheets[0])

    def activate(self, sheet: _Sheet) -> None:
        for other in self._sheets:
            if other is not sheet:
                other.clear()
        sheet.draw()
        sheet.focus()

    def next_monitor(self, sheet: _Sheet) -> None:
        self.activate(self._sheets[(self._sheets.index(sheet) + 1) % len(self._sheets)])

    def end(self, place: Place | None) -> None:
        for sheet in self._sheets:
            sheet.window.destroy()
        self._on_done(place)


class _Sheet:
    """1枚のモニターを覆う、範囲を選ぶための窓。"""

    def __init__(self, picker: RegionPicker, root: tk.Tk, monitor: Monitor) -> None:
        self._picker = picker
        self._monitor = monitor
        self._region: Region | None = None
        self._from: tuple[int, int] | None = None
        self._blocked = False
        area = monitor.area
        self.window = tk.Toplevel(root)
        self.window.overrideredirect(True)
        self.window.geometry(f"{area.width}x{area.height}{area.left:+d}{area.top:+d}")
        self.window.attributes("-topmost", True, "-alpha", 0.55)
        self._canvas = tk.Canvas(self.window, bg=_SHADE, highlightthickness=0, cursor="crosshair", takefocus=True)
        self._canvas.pack(fill="both", expand=True)
        self._canvas.bind("<ButtonPress-1>", self._press)
        self._canvas.bind("<B1-Motion>", self._drag)
        self._canvas.bind("<ButtonRelease-1>", self._release)
        self._canvas.bind("<KeyPress>", self._key)
        self._canvas.bind("<Tab>", self._tab)

    def focus(self) -> None:
        self.window.update_idletasks()
        bring_to_front(top_window(self.window.winfo_id()))
        self.window.focus_force()
        self._canvas.focus_set()

    def clear(self) -> None:
        self._region = None
        self._canvas.delete("all")

    def draw(self) -> None:
        self._canvas.delete("all")
        region = self._region
        if region is None:
            lines = ["撮影範囲をドラッグして指定してください", "キーボードで指定する場合: 矢印キー　Esc: キャンセル"]
        else:
            left, top = region.left - self._monitor.area.left, region.top - self._monitor.area.top
            self._canvas.create_rectangle(
                left, top, left + region.width, top + region.height,
                fill=_LIGHT, outline=_BLUE, width=round(4 * self._monitor.scale),
            )  # fmt: skip
            lines = [
                f"撮影範囲（{region.width} × {region.height}）",
                "矢印: 移動　Shift＋矢印: サイズ変更　Ctrl併用: 1ピクセル単位　Enter: 確定　Esc: キャンセル",
            ]
        lines.append("Tab: 次のモニターへ移動")
        if self._blocked:
            lines.append("範囲は1台のモニター内で指定してください。")
        self._write(lines)

    def _write(self, lines: list[str]) -> None:
        canvas, scale = self._canvas, self._monitor.scale
        font = (_FONT, -round(20 * scale), "bold")
        text = canvas.create_text(
            self._monitor.area.width // 2, round(24 * scale), text="\n".join(lines), font=font,
            fill="#ffffff", anchor="n", justify="center", width=round(self._monitor.area.width * 0.9),
        )  # fmt: skip
        box = canvas.bbox(text)
        margin = round(12 * scale)
        back = canvas.create_rectangle(
            box[0] - margin, box[1] - margin, box[2] + margin, box[3] + margin, fill="#000000", outline=""
        )
        canvas.tag_lower(back, text)

    def _point(self, event: Any) -> tuple[int, int]:
        """押している場所。モニターの外なら端に寄せ、理由を示す。"""
        area = self._monitor.area
        point, outside = pulled_in(area, event.x + area.left, event.y + area.top)
        self._block(outside)
        return point

    def _press(self, event: Any) -> None:
        self._from = self._point(event)
        self._region = None
        self._picker.activate(self)

    def _drag(self, event: Any) -> None:
        if self._from is None:
            return
        x, y = self._point(event)
        left, top = min(x, self._from[0]), min(y, self._from[1])
        width, height = abs(x - self._from[0]), abs(y - self._from[1])
        large = width >= MIN_SIZE and height >= MIN_SIZE
        self._region = Region(left, top, width, height) if large else None
        self.draw()

    def _release(self, event: Any) -> None:
        self._drag(event)
        self._from = None
        self._decide()

    def _decide(self) -> None:
        if self._region is not None:
            self._picker.end(Place(self._monitor, self._region))

    def _tab(self, event: Any) -> str:
        self._picker.next_monitor(self)
        return "break"

    def _key(self, event: Any) -> None:
        if event.keysym == "Escape":
            self._picker.end(None)
        elif event.keysym == "Return":
            self._decide()
        elif event.keysym in _ARROWS:
            self._arrow(event)

    def _arrow(self, event: Any) -> None:
        area = self._monitor.area
        if self._region is None:
            self._region = middle(area)
        else:
            step = 1 if event.state & _CTRL else round(_STEP * self._monitor.scale)
            across, down = (step * way for way in _ARROWS[event.keysym])
            self._region, blocked = moved(self._region, area, across, down, resize=bool(event.state & _SHIFT))
            self._block(blocked)
        self.draw()

    def _block(self, blocked: bool) -> None:
        if blocked and not self._blocked:
            self._picker.blocked()
        self._blocked = blocked


def pulled_in(area: Region, x: int, y: int) -> tuple[tuple[int, int], bool]:
    """モニターの外なら端に寄せた点と、外だったか。端の1画素は、はみ出しとみなさない。"""
    inside = min(max(x, area.left), area.right), min(max(y, area.top), area.bottom)
    return inside, abs(x - inside[0]) > 1 or abs(y - inside[1]) > 1


def moved(region: Region, area: Region, across: int, down: int, resize: bool) -> tuple[Region, bool]:
    """キーで動かした後の範囲と、モニターの端で止めたか。"""
    if resize:
        width = min(max(region.width + across, MIN_SIZE), area.right - region.left)
        height = min(max(region.height + down, MIN_SIZE), area.bottom - region.top)
        blocked = width < region.width + across or height < region.height + down
        return Region(region.left, region.top, width, height), blocked
    left = min(max(region.left + across, area.left), area.right - region.width)
    top = min(max(region.top + down, area.top), area.bottom - region.height)
    return Region(left, top, region.width, region.height), (left, top) != (region.left + across, region.top + down)


def middle(area: Region) -> Region:
    """キーで選び始めるときの範囲。モニターの真ん中に、縦横半分の大きさで置く。"""
    width, height = max(MIN_SIZE, area.width // 2), max(MIN_SIZE, area.height // 2)
    return Region(area.left + (area.width - width) // 2, area.top + (area.height - height) // 2, width, height)


class Frame:
    """撮る範囲を示す枠。マウスの操作は、下の窓にそのまま届く。"""

    def __init__(self, root: tk.Tk) -> None:
        self._root = root
        self._strips: list[tk.Toplevel] = []

    def show(self, place: Place) -> None:
        """範囲の外側に置く。端に余地がなければ内側に置く（撮影には写らない）。"""
        self.hide()
        region, area = place.region, place.monitor.area
        thickness = max(2, round(3 * place.monitor.scale))
        left = max(region.left - thickness, area.left)
        top = max(region.top - thickness, area.top)
        right = min(region.right + thickness, area.right)
        bottom = min(region.bottom + thickness, area.bottom)
        for x, y, width, height in (
            (left, top, right - left, thickness),
            (left, bottom - thickness, right - left, thickness),
            (left, top, thickness, bottom - top),
            (right - thickness, top, thickness, bottom - top),
        ):
            self._strip(x, y, width, height)

    def hide(self) -> None:
        for strip in self._strips:
            strip.destroy()
        self._strips = []

    def _strip(self, x: int, y: int, width: int, height: int) -> None:
        window = tk.Toplevel(self._root, bg=_BLUE)
        window.overrideredirect(True)
        window.geometry(f"{width}x{height}{x:+d}{y:+d}")
        window.update_idletasks()
        handle = top_window(window.winfo_id())
        self._strips.append(window)
        try:
            hide_from_capture(handle)
        except Failure:
            self.hide()
            raise
        pass_through(handle)
