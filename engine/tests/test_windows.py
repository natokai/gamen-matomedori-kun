"""本物のWindowsに問い合わせる。設定は何も変えない。"""

import ctypes
import subprocess
import sys
import threading
from collections.abc import Iterator
from dataclasses import replace

import pytest

from domain.failure import Failure
from domain.region import Place, Region
from infrastructure import screen
from infrastructure.screen import RealScreen, monitors, require_safe
from infrastructure.trash import KeepUnlessRecyclable
from infrastructure.windows import (
    SnapHotkey,
    hide_from_capture,
    is_locked,
    is_protected,
    keep_awake,
    use_real_pixels,
)

# 引数の場所に窓を出す。手前にも入力先にもならないので、PCを使っている人の操作を奪わない
WINDOW = """
import ctypes, sys, time
from ctypes import wintypes
user32 = ctypes.windll.user32
user32.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4))
user32.CreateWindowExW.restype = wintypes.HWND
user32.CreateWindowExW.argtypes = (
    wintypes.DWORD, wintypes.LPCWSTR, wintypes.LPCWSTR, wintypes.DWORD, ctypes.c_int, ctypes.c_int, ctypes.c_int,
    ctypes.c_int, wintypes.HWND, wintypes.HMENU, wintypes.HINSTANCE, wintypes.LPVOID)
user32.SetWindowDisplayAffinity.argtypes = (wintypes.HWND, wintypes.DWORD)
user32.ShowWindow.argtypes = (wintypes.HWND, ctypes.c_int)
left, top, width, height, affinity = map(int, sys.argv[1:])
# NOACTIVATE | TOOLWINDOW | TOPMOST、POPUP
window = user32.CreateWindowExW(0x08000088, "Static", "", 0x80000000, left, top, width, height, None, None, None, None)
assert window and user32.SetWindowDisplayAffinity(window, affinity)
user32.ShowWindow(window, 4)  # 手前にせずに出す
print("ready", flush=True)
message, end = wintypes.MSG(), time.time() + 20
while time.time() < end:
    while user32.PeekMessageW(ctypes.byref(message), None, 0, 0, 1):
        user32.DispatchMessageW(ctypes.byref(message))
    time.sleep(0.01)
"""


class Windows:
    def __init__(self) -> None:
        self._processes: list[subprocess.Popen[str]] = []

    def show(self, region: Region, width: int, affinity: int) -> None:
        """範囲の左端から、この幅の窓を出す。"""
        arguments = map(str, (region.left, region.top, width, region.height, affinity))
        process = subprocess.Popen([sys.executable, "-c", WINDOW, *arguments], stdout=subprocess.PIPE, text=True)
        self._processes.append(process)
        assert process.stdout
        assert process.stdout.readline() == "ready\n"

    def close(self) -> None:
        for process in self._processes:
            process.kill()
            process.wait()
            assert process.stdout
            process.stdout.close()
        self._processes = []


@pytest.fixture
def windows() -> Iterator[Windows]:
    use_real_pixels()
    made = Windows()
    yield made
    made.close()


@pytest.fixture
def region() -> Region:
    area = monitors()[0].area
    return Region(area.left + 40, area.top + 40, 50, 50)


@pytest.mark.parametrize("affinity", [0x1, 0x11])
def test_window_that_forbids_capture_is_found(windows: Windows, region: Region, affinity: int) -> None:
    assert not is_protected(region)
    windows.show(region, 50, affinity)
    assert is_protected(region)
    windows.close()
    assert not is_protected(region)


def test_only_what_is_visible_in_most_of_the_region_counts(windows: Windows, region: Region) -> None:
    windows.show(region, 20, 0x1)
    assert not is_protected(region), "一部だけなら、撮影を続ける"
    windows.show(region, 50, 0x1)
    windows.show(region, 50, 0)
    assert not is_protected(region), "上の窓に隠れていれば、撮影に影響しない"


def test_changed_monitor_is_not_safe(region: Region) -> None:
    monitor = monitors()[0]
    require_safe(Place(monitor, region))
    for changed in (
        replace(monitor, scale=monitor.scale + 0.25),
        replace(monitor, name="外したモニター"),
        replace(monitor, area=replace(monitor.area, width=monitor.area.width + 1)),
    ):
        with pytest.raises(Failure, match="screen_changed"):
            require_safe(Place(changed, region))


def test_losing_the_screen_is_told_at_once(region: Region, monkeypatch: pytest.MonkeyPatch) -> None:
    """ロックなどで読めなくなったとき。部品の中で、直るまで待ち続けない。"""
    real = RealScreen(Place(monitors()[0], region))
    try:
        monkeypatch.setattr(real._camera._duplicator, "update_frame", lambda **options: False)
        with pytest.raises(Failure, match="screen_unreadable"):
            real.read()
    finally:
        real.close()


def test_locked_pc_is_told_before_other_reasons(region: Region, monkeypatch: pytest.MonkeyPatch) -> None:
    assert not is_locked()
    monkeypatch.setattr(screen, "is_locked", lambda: True)
    with pytest.raises(Failure, match="pc_locked"):
        require_safe(Place(replace(monitors()[0], name="外したモニター"), region))


def test_keep_awake_asks_windows_for_both_screen_and_system() -> None:
    before: list[int] = []

    def ask() -> None:  # 頼んだスレッドが終わると、Windowsが元に戻す
        keep_awake(True)
        before.append(ctypes.windll.kernel32.SetThreadExecutionState(0x80000000) & 0xFFFFFFFF)

    thread = threading.Thread(target=ask)
    thread.start()
    thread.join()
    assert before == [0x80000003]


def test_never_deletes_what_cannot_be_recycled() -> None:
    guard = KeepUnlessRecyclable()
    assert guard.IFileOperationProgressSink_PreDeleteItem(None, 0x80, None) == 0
    assert guard.IFileOperationProgressSink_PreDeleteItem(None, 0, None) < 0


def test_hotkey_used_by_another_app_is_told() -> None:
    first = SnapHotkey(lambda: None)
    try:
        with pytest.raises(Failure, match="hotkey_unavailable"):
            SnapHotkey(lambda: None)
    finally:
        first.close()
    SnapHotkey(lambda: None).close()  # 終わったら、また使える


def test_window_that_would_be_captured_is_told() -> None:
    with pytest.raises(Failure, match="window_captured"):
        hide_from_capture(0)
