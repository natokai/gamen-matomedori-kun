"""撮る。読み取りと判定は1つのスレッドで続け、保存は別のスレッドで進める（DSN-0036）。"""

import queue
import threading
import time
from collections.abc import Callable
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from typing import Any, Protocol

import cv2
import numpy as np
from numpy.typing import NDArray

from domain.detector import SENSITIVITIES, ChangeDetector, Found, Gray
from domain.failure import Failure
from domain.region import Place
from domain.session import CaptureSession, Source, State
from infrastructure.log import record
from infrastructure.session_store import SessionStore
from infrastructure.windows import keep_awake

Pixels = NDArray[np.uint8]
Emit = Callable[..., None]

INTERVAL = 0.125  # 1秒に8回
UNSETTLED_AFTER = 10.0  # 動きが止まらない状態を知らせるまでの秒数（FR-0036）
WAITING_SAVES = 4  # 保存待ちの上限（DSN-0036）
READ_RETRIES = 3
RECALL_THREADS = 8
TURN_WAIT = 3.0  # めくっても変わらなければ、最後のページとみなすまでの秒数（FR-0029）
BAR_WAIT = 30.0  # 操作バーが手前のまま、めくれずに待つ秒数
BLACK = 8  # 全体がこの明るさ以下なら「真っ黒」


class Screen(Protocol):
    def read(self) -> Pixels | None: ...
    def close(self) -> None: ...


class Turner(Protocol):
    def turn(self) -> bool: ...
    def focus(self) -> None: ...


@dataclass(frozen=True)
class _Shot:
    number: int
    image: Pixels
    source: Source
    same_as: int | None = None
    sharper: bool = False


class Capture:
    def __init__(
        self,
        session: CaptureSession,
        store: SessionStore,
        open_screen: Callable[[Place], Screen],
        require_safe: Callable[[Place], None],
        sensitivity: str,
        emit: Emit,
        retry_wait: float = 1.0,
        turner: Turner | None = None,
        max_pages: int | None = None,
        automatic: bool = True,
    ) -> None:
        if session.place is None:
            raise Failure("not_allowed_now")
        self.session = session
        self._place = session.place
        self._store = store
        self._open_screen = open_screen
        self._require_safe = require_safe  # 正しく撮れない状態なら、理由を伝える（DSN-0072）
        self._emit = emit
        self._retry_wait = retry_wait
        self._turner = turner  # ページも自動でめくるときだけある（FR-0004）
        self._max_pages = max_pages
        self._automatic = automatic  # False なら、頼まれたときだけ撮る（FR-0002）
        self._found = 0  # 自動で撮った枚数。上限で止まった後の再開で、数え直す
        self._turned_at: float | None = None  # めくった時刻。新しい画面が出たら None
        self._held_since: float | None = None  # めくれずに待ち始めた時刻
        self._detector = ChangeDetector(session.place.monitor.scale, SENSITIVITIES[sensitivity], self._load)
        self._lock = threading.RLock()  # session を守る
        self._requests: queue.SimpleQueue[Callable[[], None]] = queue.SimpleQueue()
        self._shots: queue.SimpleQueue[_Shot | None] = queue.SimpleQueue()
        self._pending = 0
        self._next_number = session.last_number + 1
        self._last: Pixels | None = None
        self._screen: Screen | None = None
        self._look_again = False  # 画面が変わっていなくても、今の画面を最初から見直す
        self._moving_since: float | None = None
        self._told_unsettled = False
        self._looked: Pixels | None = None  # 真っ黒かどうかを見終えた画像
        self._told_black = False
        self._awake = False
        self._stop = threading.Event()
        self._recalled = threading.Event()  # 前に撮った画面を思い出し終えた
        self._saver = threading.Thread(target=self._save_all, name="saver")
        self._watcher = threading.Thread(target=self._watch, name="watcher")

    def start(self) -> None:
        self._saver.start()
        self._watcher.start()
        self._tell_state(None)

    def snap(self) -> None:
        """今の画面を撮る。一時停止中でも、落ち着いていなくても撮る（FR-0018）。"""
        self._requests.put(self._snap)

    def pause(self, reason: str = "user", **detail: object) -> None:
        with self._lock:
            if self.session.state is not State.CAPTURING:
                return
            self.session.pause()
        self._tell_state(reason, **detail)

    def resume(self) -> None:
        """前に撮った画面を思い出し終えるまで待つ。撮れないうちに「撮影中」と示さないため。

        正しく撮れない状態のままなら、再開せずに理由を伝える。
        """
        self._recalled.wait()
        self._require_safe(self._place)
        if self.session.state is not State.PAUSED:
            raise Failure("not_allowed_now")
        # 撮影中に戻す前に頼む。前の「めくって待っている」状態のまま動き、ページを飛ばすのを防ぐ
        self._requests.put(self._restart)
        self._requests.put(self._start_turning)
        with self._lock:
            self.session.resume()
        self._tell_state(None)

    def focus_page(self) -> None:
        """操作バーを使い終えたとき。めくる相手を手前に戻せなければ、止めて知らせる。"""
        if self._turner is None:
            raise Failure("not_allowed_now")
        if self.session.state is not State.CAPTURING:
            return  # 止まっている間は、操作バーを使い続けられるようにする
        try:
            self._turner.focus()
        except Failure as failure:
            self._halt("focus", failure)

    def close(self) -> None:
        """読み取りをやめ、保存待ちの画像を書き終えるまで待つ。"""
        self._stop.set()
        if self._watcher.is_alive():
            self._watcher.join()
            self._shots.put(None)
        if self._saver.is_alive():
            self._saver.join()

    def finish(self) -> None:
        self.close()
        with self._lock:
            self.session.finish()
            self._store.save(self.session)

    # ここから下は、読み取りのスレッドで動く

    def _watch(self) -> None:
        self._guarded(self._restore)
        self._recalled.set()
        next_time = time.monotonic()
        while not self._stop.is_set():
            self._guarded(self._step)
            next_time = max(next_time + INTERVAL, time.monotonic())
            self._stop.wait(next_time - time.monotonic())
        self._guarded(self._answer_requests)
        self._guarded(lambda: self._stay_awake(False))
        self._close_screen()

    def _guarded(self, work: Callable[[], None]) -> None:
        """想定していない失敗でも、撮れているふりをして続けない。止めて知らせ、再開で試し直せるようにする。"""
        try:
            work()
        except Exception as error:  # noqa: BLE001 - 理由は上のとおり
            self._halt("watch", error)

    def _halt(self, where: str, error: Exception) -> None:
        record(where, error)
        name = error.name if isinstance(error, Failure) else "internal_error"
        if self.session.state is State.CAPTURING:
            self.pause(name)
        else:
            self._emit("error", error=name, detail={})

    def _step(self) -> None:
        # 頼まれたことより先に見る。後から見ると、再開の準備をしないまま撮り始めることがある
        capturing = self.session.state is State.CAPTURING
        self._answer_requests()
        self._stay_awake(self.session.state is State.CAPTURING)
        if not capturing or self.session.state is not State.CAPTURING:
            self._moving_since = None
            return
        if self._pending >= WAITING_SAVES:
            return  # 保存が追いつくまで、次の自動撮影を待つ
        if not self._automatic and self._last is not None:
            return  # 手動だけなら、すぐ撮れるように最初の1回だけ読み、後は頼まれたときに読む
        try:
            image = self._read()
        except Failure as failure:
            self._halt("read", failure)
            return
        if not self._automatic:
            return
        if self._look_again:
            image = self._last if image is None else image
            self._look_again = False
        found = self._detector.observe(None if image is None else _gray(image))
        self._watch_motion()
        if self._detector.settled:
            self._watch_black()
        if found is not None and self._last is not None:
            number = self._queue(self._last, Source.AUTO, found)
            self._detector.keep(found, number)
            self._found += 1
            self._turned_at = None
        elif self._turner is not None and self._detector.settled and not self._pending:
            self._turn(self._turner)

    def _start_turning(self) -> None:
        """再開したら、画面が同じままでも次のページへ進む（FR-0029）。"""
        if self._reached_max():
            self._found = 0  # 上限で止まった後だけ、数え直す（FR-0030）
        self._turned_at = None
        self._held_since = None

    def _turn(self, turner: Turner) -> None:
        """今の画面を保存し終えているので、次のページへ進む。"""
        now = time.monotonic()
        if self._turned_at is not None:
            if now - self._turned_at >= TURN_WAIT:
                self.pause("last_page", saved=self.session.count)
            return
        if self._reached_max():
            self.pause("page_limit", saved=self.session.count, limit=self._max_pages)
        elif turner.turn():
            self._turned_at, self._held_since = now, None
        elif self._held_since is None:
            self._held_since = now
        elif now - self._held_since >= BAR_WAIT:
            raise Failure("page_window_lost")

    def _reached_max(self) -> bool:
        return self._max_pages is not None and self._found >= self._max_pages

    def _answer_requests(self) -> None:
        while not self._requests.empty():
            self._requests.get()()

    def _snap(self) -> None:
        try:
            self._read()
            end = time.monotonic() + 1
            while self._last is None and time.monotonic() < end:
                time.sleep(0.02)
                self._read()
            if self._last is None:
                raise Failure("screen_unreadable")
        except Failure as failure:
            self._halt("snap", failure)
            return
        self._look_again = True  # 新しい画面を先に読んだので、自動の検知にも見せる
        self._watch_black()
        self._queue(self._last, Source.MANUAL)

    def _read(self) -> Pixels | None:
        """読み取れないときは少し待って試し直し、だめなら伝える（FR-0035）。

        撮ってよい状態かは、読んだ後に確かめる。読んでいる間に変わっていたら、その画像を捨てるため。
        """
        for attempt in range(1, READ_RETRIES + 1):
            try:
                if self._screen is None:
                    self._screen = self._open_screen(self._place)
                image = self._screen.read()
            except Exception as error:
                record("read", error)
                self._close_screen()
                self._check()  # 読めない理由が分かるなら、そちらを伝える
                if attempt == READ_RETRIES or self._stop.wait(self._retry_wait):
                    raise Failure("screen_unreadable") from error
                continue
            self._check()
            if image is not None:
                self._last = image
            return image
        return None

    def _check(self) -> None:
        try:
            self._require_safe(self._place)
        except Exception:
            self._last = None
            self._close_screen()  # 直った後に、開き直して読む
            raise

    def _stay_awake(self, active: bool) -> None:
        if active != self._awake:
            self._awake = active
            keep_awake(active)

    def _watch_black(self) -> None:
        """撮影の防止を見分けられなかったときに備えて知らせる。黒い画面のこともあるので、撮影は続ける。"""
        image = self._last
        if image is None or image is self._looked:
            return
        self._looked = image
        # ほとんどの画面は、とびとびに見るだけで真っ黒でないと分かる
        black = bool(image[::16, ::16, :3].max() <= BLACK) and bool(_gray(image).max() <= BLACK)
        if black != self._told_black:
            self._told_black = black
            self._emit("black_screen" if black else "black_screen_gone")

    def _watch_motion(self) -> None:
        if self._detector.settled:
            self._settled()
            return
        now = time.monotonic()
        if self._moving_since is None:
            self._moving_since = now
        elif not self._told_unsettled and now - self._moving_since >= UNSETTLED_AFTER:
            self._told_unsettled = True
            self._emit("unsettled")

    def _settled(self) -> None:
        self._moving_since = None
        if self._told_unsettled:
            self._told_unsettled = False
            self._emit("settled")

    def _restart(self) -> None:
        self._detector.restart()
        self._look_again = True
        self._looked = None
        self._told_black = False
        self._settled()

    def _restore(self) -> None:
        """落ちた後の続きから撮るとき、前に自動で撮った画面を思い出す。"""
        numbers = sorted(page.number for page in self.session.pages if page.source is Source.AUTO)
        with ThreadPoolExecutor(RECALL_THREADS) as pool:
            # 終わるまで撮れないので、並べて読む。1枚ずつだと、1000枚で1分を超える
            for number, found in zip(numbers, pool.map(self._recall, numbers), strict=True):
                if found is not None:
                    self._detector.keep(found, number)

    def _recall(self, number: int) -> Found | None:
        image = None if self._stop.is_set() else self._load(number)
        return None if image is None else self._detector.recall(image)

    def _load(self, number: int) -> Gray | None:
        image = self._store.read_image(self.session.id, number)
        return None if image is None else _gray(image)

    def _queue(self, image: Pixels, source: Source, found: Found | None = None) -> int:
        number, self._next_number = self._next_number, self._next_number + 1
        with self._lock:
            self._pending += 1
        self._shots.put(
            _Shot(number, image, source, found.same_as if found else None, found.sharper if found else False)
        )
        return number

    def _close_screen(self) -> None:
        screen, self._screen = self._screen, None
        if screen is not None:
            try:
                screen.close()
            except Exception as error:  # noqa: BLE001 - 後始末の失敗で、撮影を止めない
                record("close_screen", error)

    # ここから下は、保存のスレッドで動く

    def _save_all(self) -> None:
        while (shot := self._shots.get()) is not None:
            try:
                self._save(shot)
            except Exception as error:  # noqa: BLE001 - どの失敗でも、残せなかったことを必ず伝える
                record("save", error, page=shot.number)
                self._report_unsaved(shot.number, error)
            finally:
                with self._lock:
                    self._pending -= 1

    def _save(self, shot: _Shot) -> None:
        """画像を書き終えてから記録に加え、最後に知らせる。枚数に数えるのは、ここまで終わったものだけ。"""
        self._store.write_page(self.session.id, shot.number, shot.image[:, :, :3])
        with self._lock:
            if shot.source is Source.MANUAL:
                self.session.add_manual(shot.number)
            else:
                self.session.add_auto(shot.number, shot.same_as, shot.sharper)
            self._store.save(self.session)
            count = self.session.count
        self._emit("page_saved", page=shot.number, count=count)

    def _report_unsaved(self, number: int, error: Exception) -> None:
        name = error.name if isinstance(error, Failure) else "internal_error"
        with self._lock:
            if all(page.number != number for page in self.session.pages):
                self._requests.put(lambda: self._detector.forget(number))
            saved = self.session.count
            capturing = self.session.state is State.CAPTURING
            if capturing:
                self.session.pause()
        if capturing:
            self._tell_state(name, saved=saved)
        else:
            self._emit("error", error=name, detail={"saved": saved})

    # どのスレッドからも使う

    def _tell_state(self, reason: str | None, **detail: Any) -> None:
        self._emit(
            "state",
            state=self.session.state.value,
            reason=reason,
            detail=detail,
            session=self.session.id,
            count=self.session.count,
        )


def _gray(image: Pixels) -> Gray:
    code = cv2.COLOR_BGRA2GRAY if image.shape[2] == 4 else cv2.COLOR_BGR2GRAY
    return np.asarray(cv2.cvtColor(image, code), dtype=np.uint8)
