"""自動ページ送り（DSN-0068）。対象の窓に矢印キーを送る。キーは、覚えた相手が手前にあるときだけ送る。"""

import ctypes
import os
import time
from collections import Counter
from collections.abc import Callable
from ctypes import wintypes

from domain.failure import Failure
from domain.region import Region
from infrastructure.windows import bring_to_front, seen_in

_user32 = ctypes.WinDLL("user32", use_last_error=True)
_KEYS = {"right": 0x27, "left": 0x25, "up": 0x26, "down": 0x28}  # 矢印キー
_DESKTOP = {"Progman", "WorkerW"}  # デスクトップ。ページを送る相手にしない
_EXTENDED, _UP = 0x1, 0x2
# 押している間は送らないキー。組み合わさって別の操作になるのを防ぐ
_HELD = (0x10, 0x11, 0x12, 0x5B, 0x5C)  # Shift、Ctrl、Alt、左右のWindows
# 操作バーで押したもの。離す前に相手へ戻すと、相手に届く
_PRESSED = (0x01, 0x09, 0x0D, 0x20)  # マウスの左、Tab、Enter、Space
RELEASE_WAIT = 1.0
FRONT_WAIT = 0.5


class _KeyInput(ctypes.Structure):
    _fields_ = (
        ("key", wintypes.WORD),
        ("scan", wintypes.WORD),
        ("flags", wintypes.DWORD),
        ("time", wintypes.DWORD),
        ("extra", ctypes.c_size_t),
    )


class _Input(ctypes.Structure):
    _fields_ = (("type", wintypes.DWORD), ("key", _KeyInput), ("padding", ctypes.c_ubyte * 8))


_user32.SendInput.argtypes = (wintypes.UINT, ctypes.POINTER(_Input), ctypes.c_int)
_user32.GetForegroundWindow.restype = wintypes.HWND
_user32.GetClassNameW.argtypes = (wintypes.HWND, wintypes.LPWSTR, ctypes.c_int)
_user32.GetWindowThreadProcessId.argtypes = (wintypes.HWND, ctypes.POINTER(wintypes.DWORD))
_user32.GetAsyncKeyState.argtypes = (ctypes.c_int,)
_user32.GetAsyncKeyState.restype = wintypes.SHORT


class PageTurner:
    def __init__(self, region: Region, direction: str) -> None:
        """範囲の中でいちばん広く見えている窓を、めくる相手として覚える。"""
        found = Counter(window.handle for window in seen_in(region) if window is not None)
        self._target = found.most_common(1)[0][0] if found else 0
        if not self._target or _class_of(self._target) in _DESKTOP:
            raise Failure("page_window_missing")
        self._key = _KEYS[direction]

    def turn(self) -> bool:
        """1回めくる。操作バーか、ほかのキーを使っている間は送らず、False を返す。"""
        front = _front()
        if front != self._target:
            if _is_ours(front):
                return False
            raise Failure("page_window_lost")  # 別の作業を始めたとみなし、手前には戻さない
        if any(_is_down(key) for key in _HELD):
            return False
        self._send()
        return True

    def focus(self) -> None:
        """操作バーを使い終えたとき、相手を手前に戻す。手前にする権利は、操作バーが先に渡しておく。"""
        front = _front()
        if front == self._target:
            return
        if front and not _is_ours(front):
            raise Failure("page_window_lost")
        _wait_until(lambda: not any(_is_down(key) for key in _PRESSED), RELEASE_WAIT)
        bring_to_front(self._target)
        if not _wait_until(lambda: _front() == self._target, FRONT_WAIT):
            raise Failure("page_window_lost")

    def _send(self) -> None:
        scan = _user32.MapVirtualKeyW(self._key, 0)
        events = (_Input * 2)(
            _Input(1, _KeyInput(self._key, scan, _EXTENDED, 0, 0)),
            _Input(1, _KeyInput(self._key, scan, _EXTENDED | _UP, 0, 0)),
        )
        if _user32.SendInput(2, events, ctypes.sizeof(_Input)) != 2:
            raise Failure("page_window_lost")


def _front() -> int:
    return _user32.GetForegroundWindow() or 0


def _is_down(key: int) -> bool:
    return bool(_user32.GetAsyncKeyState(key) & 0x8000)


def _is_ours(window: int) -> bool:
    pid = wintypes.DWORD()
    _user32.GetWindowThreadProcessId(window, ctypes.byref(pid))
    return pid.value in (os.getpid(), os.getppid())


def _class_of(window: int) -> str:
    name = ctypes.create_unicode_buffer(256)
    _user32.GetClassNameW(window, name, 256)
    return name.value


def _wait_until(done: Callable[[], bool], seconds: float) -> bool:
    end = time.monotonic() + seconds
    while not done():
        if time.monotonic() >= end:
            return False
        time.sleep(0.01)
    return True
