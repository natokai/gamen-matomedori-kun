"""画面の読み取り。dxcamで、撮影範囲だけを読む（DSN-0055）。"""

import ctypes
import importlib
import re
from ctypes import wintypes
from typing import Any

import dxcam
import numpy as np
from numpy.typing import NDArray

from domain.failure import Failure
from domain.region import Monitor, Place, Region
from infrastructure.windows import is_locked, is_protected

_user32 = ctypes.WinDLL("user32", use_last_error=True)
_shcore = ctypes.WinDLL("shcore")


class _MonitorInfo(ctypes.Structure):
    _fields_ = (
        ("size", wintypes.DWORD),
        ("area", wintypes.RECT),
        ("work", wintypes.RECT),
        ("flags", wintypes.DWORD),
        ("name", wintypes.WCHAR * 32),
    )


_EnumProc = ctypes.WINFUNCTYPE(
    wintypes.BOOL, wintypes.HMONITOR, wintypes.HDC, ctypes.POINTER(wintypes.RECT), wintypes.LPARAM
)
_user32.EnumDisplayMonitors.argtypes = (wintypes.HDC, ctypes.c_void_p, _EnumProc, wintypes.LPARAM)
_user32.GetMonitorInfoW.argtypes = (wintypes.HMONITOR, ctypes.POINTER(_MonitorInfo))
_shcore.GetDpiForMonitor.argtypes = (
    wintypes.HMONITOR,
    ctypes.c_int,
    ctypes.POINTER(wintypes.UINT),
    ctypes.POINTER(wintypes.UINT),
)


def monitors() -> list[Monitor]:
    """つながっているモニター。主モニターを先頭にする。"""
    found: list[tuple[bool, Monitor]] = []

    def add(handle: int, dc: int, rect: Any, data: int) -> bool:
        info = _MonitorInfo()
        info.size = ctypes.sizeof(info)
        x, y = wintypes.UINT(96), wintypes.UINT(96)
        if (
            _user32.GetMonitorInfoW(handle, ctypes.byref(info))
            and _shcore.GetDpiForMonitor(handle, 0, ctypes.byref(x), ctypes.byref(y)) == 0
        ):
            area = info.area
            region = Region(area.left, area.top, area.right - area.left, area.bottom - area.top)
            found.append((bool(info.flags & 1), Monitor(info.name, region, x.value / 96)))
        return True

    if not _user32.EnumDisplayMonitors(None, None, _EnumProc(add), 0):
        raise ctypes.WinError(ctypes.get_last_error())
    return [monitor for _, monitor in sorted(found, key=lambda item: not item[0])]


def require_safe(place: Place) -> None:
    """違うものを撮るおそれがあれば、理由を伝える（FR-0034、DSN-0072）。"""
    if is_locked():
        raise Failure("pc_locked")
    if place.monitor not in monitors():  # 外れた、または位置、大きさ、拡大率が変わった
        raise Failure("screen_changed")
    if is_protected(place.region):
        raise Failure("capture_protected")


class RealScreen:
    """実際の画面の、決めた範囲だけを読む。作ったスレッドだけで使う。"""

    def __init__(self, place: Place) -> None:
        region, area = place.region, place.monitor.area
        left, top = region.left - area.left, region.top - area.top
        self._box = (left, top, left + region.width, top + region.height)
        self._camera = _open_camera(place.monitor)

    def read(self) -> NDArray[np.uint8] | None:
        """青、緑、赤、予備の順の画像。前に読んだときから変わっていなければ None。"""
        image: NDArray[np.uint8] | None = self._camera.grab(region=self._box, new_frame_only=True)
        return image

    def close(self) -> None:
        self._camera.release()


def _lost() -> None:
    raise Failure("screen_unreadable")


def _open_camera(monitor: Monitor) -> Any:
    importlib.reload(dxcam)  # 部品は、最初に見つけた画面の一覧を使い続ける。つなぎ直した画面を見つけるため、取り直す
    for match in re.finditer(r"Device\[(\d+)\] Output\[(\d+)\]", dxcam.output_info()):
        camera: Any = dxcam.create(
            device_idx=int(match[1]), output_idx=int(match[2]), output_color="BGRA", processor_backend="numpy"
        )
        if camera._output.devicename == monitor.name:
            # 部品は、ロックなどで読めなくなると、直るまで中でやり直し続ける。その間は止まったことを知らせられないため、
            # すぐに失敗として受け取り、開き直す
            camera._recover_output = _lost
            return camera
        camera.release()
    raise Failure("screen_unreadable")
