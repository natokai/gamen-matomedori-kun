"""Windowsの機能の呼び出し。"""

import ctypes
import os
import threading
from collections.abc import Callable
from ctypes import wintypes
from dataclasses import dataclass

from domain.failure import Failure
from domain.region import Region
from infrastructure.log import record

_user32 = ctypes.WinDLL("user32", use_last_error=True)
_kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
_wtsapi32 = ctypes.WinDLL("wtsapi32", use_last_error=True)
_dwmapi = ctypes.WinDLL("dwmapi")
_user32.GetAncestor.argtypes = (wintypes.HWND, wintypes.UINT)
_user32.GetAncestor.restype = wintypes.HWND
_user32.SetWindowDisplayAffinity.argtypes = (wintypes.HWND, wintypes.DWORD)
_user32.SetForegroundWindow.argtypes = (wintypes.HWND,)
_user32.GetWindowLongPtrW.argtypes = (wintypes.HWND, ctypes.c_int)
_user32.GetWindowLongPtrW.restype = ctypes.c_ssize_t
_user32.SetWindowLongPtrW.argtypes = (wintypes.HWND, ctypes.c_int, ctypes.c_ssize_t)
_user32.SetWindowLongPtrW.restype = ctypes.c_ssize_t
_user32.SetWindowPos.argtypes = (wintypes.HWND, wintypes.HWND, *(ctypes.c_int,) * 4, wintypes.UINT)

_user32.SetLayeredWindowAttributes.argtypes = (wintypes.HWND, wintypes.DWORD, ctypes.c_ubyte, wintypes.DWORD)

_EnumProc = ctypes.WINFUNCTYPE(wintypes.BOOL, wintypes.HWND, wintypes.LPARAM)
_user32.EnumWindows.argtypes = (_EnumProc, wintypes.LPARAM)
_user32.IsWindowVisible.argtypes = (wintypes.HWND,)
_user32.IsIconic.argtypes = (wintypes.HWND,)
_user32.GetWindowRect.argtypes = (wintypes.HWND, ctypes.POINTER(wintypes.RECT))
_user32.GetWindowDisplayAffinity.argtypes = (wintypes.HWND, ctypes.POINTER(wintypes.DWORD))
_user32.GetWindowThreadProcessId.argtypes = (wintypes.HWND, ctypes.POINTER(wintypes.DWORD))
_dwmapi.DwmGetWindowAttribute.argtypes = (wintypes.HWND, wintypes.DWORD, ctypes.c_void_p, wintypes.DWORD)
_kernel32.SetThreadExecutionState.argtypes = (wintypes.DWORD,)
_kernel32.SetThreadExecutionState.restype = wintypes.DWORD
_kernel32.GetCurrentProcess.restype = wintypes.HANDLE
_kernel32.SetPriorityClass.argtypes = (wintypes.HANDLE, wintypes.DWORD)
_wtsapi32.WTSQuerySessionInformationW.argtypes = (
    wintypes.HANDLE,
    wintypes.DWORD,
    ctypes.c_int,
    ctypes.POINTER(ctypes.c_void_p),
    ctypes.POINTER(wintypes.DWORD),
)
_wtsapi32.WTSFreeMemory.argtypes = (ctypes.c_void_p,)


class _SessionInfo(ctypes.Structure):
    """WTSINFOEXWの先頭。レベル1だけがある。"""

    _fields_ = (
        ("level", wintypes.DWORD),
        ("padding", wintypes.DWORD),
        ("session", wintypes.DWORD),
        ("state", ctypes.c_int),
        ("flags", wintypes.LONG),
    )


_GRID = 10  # 範囲を縦横にこの数で分けた点で、窓の占める割合を見る

_MOD_ALT, _MOD_CONTROL, _MOD_NOREPEAT = 1, 2, 0x4000
_VK_F9 = 0x78
_WM_HOTKEY, _WM_QUIT = 0x0312, 0x0012


def use_real_pixels() -> None:
    """拡大率に左右されず、画面の実際の画素で位置を扱う（DSN-0002）。"""
    _user32.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4))


def top_window(child: int) -> int:
    return int(_user32.GetAncestor(child, 2))


def hide_from_capture(window: int) -> None:
    if not _user32.SetWindowDisplayAffinity(window, 0x11):
        raise Failure("window_captured")


def pass_through(window: int) -> None:
    """マウスも入力先も受け取らない、見せるだけの窓にする。"""
    # LAYERED | TRANSPARENT | TOOLWINDOW | NOACTIVATE
    style = _user32.GetWindowLongPtrW(window, -20) | 0x80000 | 0x20 | 0x80 | 0x08000000
    _user32.SetWindowLongPtrW(window, -20, style)
    _user32.SetLayeredWindowAttributes(window, 0, 255, 0x2)
    # TOPMOST。大きさ、位置、入力先は変えない
    _user32.SetWindowPos(window, -1, 0, 0, 0, 0, 0x1 | 0x2 | 0x10)


def bring_to_front(window: int) -> bool:
    return bool(_user32.SetForegroundWindow(window))


def allow_foreground(pid: int) -> None:
    """囲み終えた後、操作バーが自分で手前に戻れるようにする。"""
    _user32.AllowSetForegroundWindow(pid)


def keep_awake(active: bool) -> None:
    """スリープと画面の消灯を止める、または元に戻す（FR-0023）。呼んだスレッドが動いている間だけ効く。"""
    # CONTINUOUS | SYSTEM_REQUIRED | DISPLAY_REQUIRED
    if not _kernel32.SetThreadExecutionState(0x80000003 if active else 0x80000000):
        raise ctypes.WinError(ctypes.get_last_error())


def work_quietly(active: bool) -> None:
    """文字を読み取る間は、ほかのアプリにCPUを譲る。撮影の間は、ふつうに戻す。"""
    # BELOW_NORMAL、NORMAL
    if not _kernel32.SetPriorityClass(_kernel32.GetCurrentProcess(), 0x4000 if active else 0x20):
        raise ctypes.WinError(ctypes.get_last_error())


def is_locked() -> bool:
    """PCがロックされているか。"""
    found, size = ctypes.c_void_p(), wintypes.DWORD()
    this_session, session_info_ex = 0xFFFFFFFF, 25
    if not _wtsapi32.WTSQuerySessionInformationW(
        None, this_session, session_info_ex, ctypes.byref(found), ctypes.byref(size)
    ):
        raise ctypes.WinError(ctypes.get_last_error())
    try:
        return bool(ctypes.cast(found, ctypes.POINTER(_SessionInfo)).contents.flags == 0)
    finally:
        _wtsapi32.WTSFreeMemory(found)


@dataclass(frozen=True)
class ShownWindow:
    handle: int
    place: tuple[int, int, int, int]  # 左、上、右、下
    protected: bool  # 撮影を防ぐ設定がある


def seen_in(region: Region) -> list[ShownWindow | None]:
    """範囲を縦横に分けた点ごとに、いちばん手前に見えている窓。このアプリの窓は除く。"""
    windows = _shown_windows()
    points = [
        (
            region.left + region.width * (2 * column + 1) // (2 * _GRID),
            region.top + region.height * (2 * row + 1) // (2 * _GRID),
        )
        for row in range(_GRID)
        for column in range(_GRID)
    ]
    # 手前から順に並んでいるので、最初に当たったものが見えている
    return [next((w for w in windows if _covers(w.place, x, y)), None) for x, y in points]


def is_protected(region: Region) -> bool:
    """範囲の半分より多くで、撮影を防ぐ設定の窓が見えているか。"""
    if not any(window.protected for window in _shown_windows()):
        return False
    seen = seen_in(region)
    return sum(window is not None and window.protected for window in seen) * 2 > len(seen)


def _covers(place: tuple[int, int, int, int], x: int, y: int) -> bool:
    left, top, right, bottom = place
    return left <= x < right and top <= y < bottom


def _shown_windows() -> list[ShownWindow]:
    """見えている窓。手前から順に並ぶ。"""
    ours = {os.getpid(), os.getppid()}
    windows: list[ShownWindow] = []

    def add(window: int, data: int) -> bool:
        pid, cloaked, affinity, rect = wintypes.DWORD(), wintypes.DWORD(), wintypes.DWORD(), wintypes.RECT()
        if not _user32.IsWindowVisible(window) or _user32.IsIconic(window):
            return True
        _user32.GetWindowThreadProcessId(window, ctypes.byref(pid))
        _dwmapi.DwmGetWindowAttribute(window, 14, ctypes.byref(cloaked), ctypes.sizeof(cloaked))
        see_through = _user32.GetWindowLongPtrW(window, -20) & 0x20  # 重ねて使う、マウスを受け取らない窓
        if pid.value in ours or cloaked.value or see_through:
            return True
        if _user32.GetWindowRect(window, ctypes.byref(rect)):
            _user32.GetWindowDisplayAffinity(window, ctypes.byref(affinity))
            place = rect.left, rect.top, rect.right, rect.bottom
            windows.append(ShownWindow(window, place, affinity.value != 0))
        return True

    if not _user32.EnumWindows(_EnumProc(add), 0):
        raise ctypes.WinError(ctypes.get_last_error())
    return windows


class SnapHotkey:
    """手動で撮るキー（Ctrl + Alt + F9）。ほかのアプリを使っている間も受け取る。"""

    def __init__(self, on_press: Callable[[], None]) -> None:
        self._on_press = on_press
        self._ready = threading.Event()
        self._failure: Failure | None = None
        self._thread_id = 0
        self._thread = threading.Thread(target=self._listen, name="hotkey", daemon=True)
        self._thread.start()
        self._ready.wait()
        if self._failure is not None:
            raise self._failure

    def close(self) -> None:
        _user32.PostThreadMessageW(self._thread_id, _WM_QUIT, 0, 0)
        self._thread.join(2)

    def _listen(self) -> None:
        self._thread_id = _kernel32.GetCurrentThreadId()
        if not _user32.RegisterHotKey(None, 1, _MOD_CONTROL | _MOD_ALT | _MOD_NOREPEAT, _VK_F9):
            self._failure = Failure("hotkey_unavailable")
            self._ready.set()
            return
        self._ready.set()
        message = wintypes.MSG()
        while _user32.GetMessageW(ctypes.byref(message), None, 0, 0) > 0:
            if message.message == _WM_HOTKEY:
                try:
                    self._on_press()
                except Failure as failure:
                    record("hotkey", failure)
        _user32.UnregisterHotKey(None, 1)
