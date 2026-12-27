"""指示を受け取り、application を呼ぶ。部品の組み立てもここで行う（DSN-0006）。"""

import argparse
import os
import queue
import sys
import threading
import tkinter as tk
from collections.abc import Callable
from dataclasses import asdict
from datetime import datetime
from pathlib import Path
from typing import Any, TextIO

import protocol
from application.capture import Capture
from application.export import Format, export, require_folder
from application.reading import Image, Images, Reader, Reading
from application.search import names_with, search
from domain.failure import Failure
from domain.period import Period
from domain.region import Place
from domain.session import CaptureSession, State
from infrastructure.image_exporter import ImageExporter
from infrastructure.log import open_log, record
from infrastructure.overlay import Frame, RegionPicker
from infrastructure.page_turner import PageTurner
from infrastructure.pdf_exporter import PdfExporter
from infrastructure.saved import Saved, SavedStore, latest_pdf
from infrastructure.screen import RealScreen, monitors, require_safe
from infrastructure.session_store import SessionStore
from infrastructure.settings import SettingsStore
from infrastructure.text_store import TextStore
from infrastructure.windows import SnapHotkey, allow_foreground, use_real_pixels
from infrastructure.workspace import Workspace

POLL_MS = 10
MODELS = Path(sys.base_prefix).parent / "models"  # 文字の認識用のデータ。Pythonと並べて置く


class Channel:
    """標準出力。どのスレッドからでも、1行ずつ送る。"""

    def __init__(self, stream: TextIO) -> None:
        self._stream = stream
        self._lock = threading.Lock()

    def send(self, line: str) -> None:
        with self._lock:
            try:
                self._stream.write(line + "\n")
                self._stream.flush()
            except (OSError, ValueError) as error:
                # 相手が落ちた。標準入力も閉じるので、終わる処理はそちらで行う
                record("send", error)

    def event(self, name: str, **data: object) -> None:
        self.send(protocol.event(name, data))


class Reply:
    """1つの指示への返事。必ず1回だけ返す。"""

    def __init__(self, channel: Channel, id: int, name: str) -> None:
        self._channel = channel
        self._id = id
        self._name = name

    def done(self, **data: object) -> None:
        self._channel.send(protocol.done(self._id, data))

    def failed(self, error: Exception) -> None:
        record(self._name, error)
        self._channel.send(
            protocol.failed(self._id, error if isinstance(error, Failure) else Failure("internal_error"))
        )


Handler = Callable[[dict[str, Any], Reply], None]
Work = Callable[[], None]


class Engine:
    """指示を、今の状態でできるものだけ行う。このクラスは、いつも主のスレッドで動く。"""

    def __init__(self, channel: Channel, workspace: Workspace, root: tk.Tk, post: Callable[[Work], None]) -> None:
        self._channel = channel
        self._workspace = workspace
        self._store = SessionStore(workspace.folder)
        self._settings = SettingsStore(workspace.folder)
        self._root = root
        self._post = post
        self._frame = Frame(root)
        self._texts = TextStore(workspace.folder / "文字")
        self._reading = Reading(self._find_images, self._texts, open_reader, channel.event)
        self._ready = False
        self._busy = False  # 範囲を選ぶ間と、終わりの処理の間。ほかの指示は受け付けない
        self._exporting: threading.Thread | None = None  # 書き出しの間も、選択と並べ替えはできる
        self._closing = threading.Event()  # アプリを閉じた。書き出しで、文字の読み取りを待たない
        self._place: Place | None = None  # 選んでから、撮り終えるまでの範囲
        self._capture: Capture | None = None
        self._hotkey: SnapHotkey | None = None
        self._editing: CaptureSession | None = None
        self._handlers: dict[str, Handler] = {
            "hello": self._hello,
            "ping": lambda args, reply: reply.done(),
            "set_settings": self._set_settings,
            "select_region": self._select_region,
            "drop_region": self._drop_region,
            "start": self._start,
            "focus_page": self._focus_page,
            "snap": self._snap,
            "pause": self._pause,
            "resume": self._resume,
            "finish": self._finish,
            "list_sessions": self._list_sessions,
            "list_saved": self._list_saved,
            "open_saved": self._open_saved,
            "search": self._search,
            "read_text": self._read_text,
            "open_session": self._open_session,
            "reopen_capture": self._reopen_capture,
            "delete_session": self._delete_session,
            "delete_saved": self._delete_saved,
            "arrange": self._arrange,
            "export": self._export,
            "close_session": self._close_session,
        }

    def handle(self, line: str) -> None:
        try:
            command = protocol.parse(line)
        except protocol.BadLine as bad:
            record("protocol", bad.failure)
            if bad.id is None:
                self._tell(bad.failure)
            else:
                self._channel.send(protocol.failed(bad.id, bad.failure))
            return
        reply = Reply(self._channel, command.id, command.name)
        try:
            if command.name != "ping" and self._ready == (command.name == "hello"):
                raise Failure("not_allowed_now")
            if self._busy and command.name != "ping":
                raise Failure("not_allowed_now")
            self._handlers[command.name](command.args, reply)
        except Exception as error:  # noqa: BLE001 - 1つの指示の失敗で全体を落とさず、必ず返事をする
            reply.failed(error)

    def close(self) -> None:
        """標準入力が閉じたとき。保存待ちの画像を書き終えてから終わる。見えないまま撮り続けない。"""
        self._reading.stop()
        if self._capture is not None:
            self._capture.close()
        if self._exporting is not None:
            self._closing.set()  # 閉じた後まで、読み取りのために残らない
            self._exporting.join()
        self._workspace.release()
        self._root.destroy()

    def _tell(self, failure: Failure) -> None:
        self._channel.event("error", error=failure.name, detail=failure.detail)

    def _in_background(self, reply: Reply, work: Callable[[], Work]) -> None:
        """時間のかかる処理を別のスレッドで行う。work が返した処理は、主のスレッドで行う。"""
        self._busy = True

        def run() -> None:
            try:
                after = work()
            except Exception as error:  # noqa: BLE001 - 失敗も必ず返事にする
                failed = error
                self._post(lambda: self._end_background(lambda: reply.failed(failed)))
            else:
                self._post(lambda: self._end_background(after))

        threading.Thread(target=run, name="background").start()

    def _aside(self, reply: Reply, work: Callable[[], dict[str, object]]) -> None:
        """書き出し先を読む処理。遅いドライブでも、指示の受け取りを止めない。ほかの指示も断らない。"""

        def run() -> None:
            try:
                data = work()
            except Exception as error:  # noqa: BLE001 - 失敗も必ず返事にする
                reply.failed(error)
            else:
                reply.done(**data)

        threading.Thread(target=run, name="aside", daemon=True).start()

    def _saved(self) -> SavedStore:
        chosen = self._settings.current.export_folder
        return SavedStore(Path(chosen) if chosen else self._workspace.default_export, chosen is not None)

    def _find_images(self) -> Images:
        """文字を読み取る画像。撮影履歴と、今の書き出し先（FR-0097）。"""
        store = self._saved()
        items = self._session_images(self._store.ids())
        try:
            folders = store.all()
        except Failure as failure:
            record("find_images", failure)  # 使えない間は、前に読み取った文字を残しておく
            return Images([self._workspace.folder], items)
        items += _saved_images(store, folders)
        return Images([self._workspace.folder, store.root], items)

    def _session_images(self, ids: list[str]) -> list[Image]:
        return [Image(path, id) for id in ids for path in self._store.images(id)]

    def _end_background(self, after: Work) -> None:
        self._busy = False
        after()

    # 始める前

    def _hello(self, args: dict[str, Any], reply: Reply) -> None:
        if args["app"] != protocol.APP_VERSION:
            raise Failure("version_mismatch")
        self._workspace.occupy()
        open_log(self._workspace.log)
        self._store.clean()
        try:
            self._settings.load()
        except Failure as failure:
            record("settings", failure)
            self._tell(failure)
        self._ready = True
        reply.done(workspace=str(self._workspace.folder), interrupted=self._interrupted(), **self._shown_settings())
        self._reading.start()

    def _interrupted(self) -> dict[str, object] | None:
        """「完了」で終わっていない、いちばん新しい撮影。"""
        for id in self._store.ids():
            try:
                state, count = self._store.summary(id)
            except Failure:
                continue  # 新しい版の撮影。開こうとしたときに知らせる
            if state is not State.FINISHED and count:
                return {"session": id, "count": count}
        return None

    def _shown_settings(self) -> dict[str, object]:
        return {**asdict(self._settings.current), "default_export_folder": str(self._workspace.default_export)}

    def _set_settings(self, args: dict[str, Any], reply: Reply) -> None:
        before = self._settings.current.export_folder
        self._settings.change(**args)
        if self._settings.current.export_folder != before:
            self._reading.refresh()  # 読み取る画像が変わる
        reply.done(**self._shown_settings())

    # 範囲を選ぶ

    def _select_region(self, args: dict[str, Any], reply: Reply) -> None:
        self._require(self._capture is None and self._editing is None)
        before = self._place  # 選び直すのをやめたら、前の範囲のままにする
        self._frame.hide()

        def done(place: Place | None) -> None:
            self._busy = False
            try:
                self._place = place or before
                allow_foreground(os.getppid())
                self._show_frame()
            except Exception as error:  # noqa: BLE001 - 画面の部品からの呼び出しでも、必ず返事をする
                self._place = before
                reply.failed(error)
            else:
                reply.done(selected=self._place is not None)

        self._busy = True
        try:
            RegionPicker(self._root, monitors(), done, lambda: self._tell(Failure("region_spans_monitors")))
        except Exception:
            self._busy = False
            self._show_frame()
            raise

    def _drop_region(self, args: dict[str, Any], reply: Reply) -> None:
        """撮り始める前にやめた。"""
        self._require(self._capture is None)
        self._forget_place()
        reply.done()

    def _forget_place(self) -> None:
        self._place = None
        self._show_frame()

    def _show_frame(self) -> None:
        # 画面の構成が変わったら出さない。違う場所を示すため
        if self._place is None or self._place.monitor not in monitors():
            self._frame.hide()
            return
        try:
            self._frame.show(self._place)
        except Failure as failure:
            record("frame", failure)
            self._tell(failure)

    # 撮る

    def _start(self, args: dict[str, Any], reply: Reply) -> None:
        self._require(self._capture is None and self._editing is None)
        place = self._picked()
        try:
            if place.monitor not in monitors():
                raise Failure("region_lost")
            direction = self._settings.current.turn_direction
            turner = PageTurner(place.region, direction) if args["turn_pages"] else None
            session = self._store.create(place, datetime.now())
            self._begin(session, turner)
        except Exception:
            self._forget_place()
            raise
        reply.done(session=session.id)

    def _reopen_capture(self, args: dict[str, Any], reply: Reply) -> None:
        """Pythonが起動し直したとき。撮影中だったものを、一時停止した状態で開く。"""
        self._require(self._capture is None and self._editing is None)
        opened = self._store.open(args["session"])
        session = opened.session
        self._require(session.state is not State.FINISHED and session.place is not None)
        session.state = State.PAUSED
        self._place = session.place
        self._begin(session, None)  # 自動でめくるのは、毎回オフから始める
        self._show_frame()
        reply.done(session=session.id, count=session.count, unreadable=opened.unreadable)

    def _begin(self, session: CaptureSession, turner: PageTurner | None) -> None:
        self._reading.stop()  # 撮影中は読み取らない（FR-0098）
        self._capture = Capture(
            session,
            self._store,
            RealScreen,
            require_safe,
            self._settings.current.sensitivity,
            self._on_capture,
            turner=turner,
            max_pages=self._settings.current.max_pages,
            automatic=self._settings.current.automatic,
        )
        self._capture.start()
        try:
            self._hotkey = SnapHotkey(self._capture.snap)
        except Failure as failure:
            record("hotkey", failure)
            self._tell(failure)  # キーが使えなくても、ボタンで撮れる

    def _on_capture(self, name: str, **data: object) -> None:
        self._channel.event(name, **data)
        if name == "state":
            self._post(self._show_frame)  # 画面の構成が変わって止まったら、枠を消す。戻ったら、また出す

    def _focus_page(self, args: dict[str, Any], reply: Reply) -> None:
        self._capturing().focus_page()
        reply.done()

    def _snap(self, args: dict[str, Any], reply: Reply) -> None:
        self._capturing().snap()
        reply.done()

    def _pause(self, args: dict[str, Any], reply: Reply) -> None:
        self._capturing().pause()
        reply.done()

    def _resume(self, args: dict[str, Any], reply: Reply) -> None:
        capture = self._capturing()

        def work() -> Work:
            capture.resume()
            return reply.done

        self._in_background(reply, work)

    def _finish(self, args: dict[str, Any], reply: Reply) -> None:
        capture = self._capturing()
        if self._hotkey is not None:
            self._hotkey.close()
            self._hotkey = None

        def work() -> Work:
            capture.finish()
            return after

        def after() -> None:
            self._capture = None
            self._forget_place()
            session = capture.session
            if session.count == 0:
                self._store.remove_if_empty(session.id)
                self._reading.start()
                reply.done(session=None, pages=[], unreadable=0)
                return
            self._editing = session
            reply.done(**_shown_pages(session, 0))
            self._reading.start()

        self._in_background(reply, work)

    # 編集する

    def _list_sessions(self, args: dict[str, Any], reply: Reply) -> None:
        store = self._saved()

        def work() -> dict[str, object]:
            left = self._reading.left  # 探す前に見る。後だと、探し終えた後に読んだものまで含めてしまう
            try:
                saved = store.all()
            except Failure as failure:
                record("list_sessions", failure)
                saved = None  # 書き出し先が使えないので、PDFがあるかどうかは分からない
            all_ids = self._store.ids()
            ids = [id for id in all_ids if _period(args).has(id)]
            if args["query"] is not None:
                found = names_with(args["query"], self._session_images(ids), self._texts)
                ids = [id for id in ids if id in found]
            sessions: list[dict[str, object]] = []
            for id in ids:
                try:
                    _, count = self._store.summary(id)
                except Failure:
                    count = None  # 新しい版の撮影。このアプリでは開けない
                pdf = None if saved is None else latest_pdf(id, saved)
                sessions.append({"session": id, "count": count, "pdf": pdf})
            return {
                "sessions": sessions,
                "total": len(all_ids),
                "folder": None if saved is None else str(store.root),
                "left": left,
            }

        self._aside(reply, work)

    def _list_saved(self, args: dict[str, Any], reply: Reply) -> None:
        store = self._saved()
        query, period = args["query"], _period(args)
        if query is None and period == Period():
            self._reading.refresh()  # アプリの外で、増えたり消えたりしていることがある。検索のたびには数え直さない

        def work() -> dict[str, object]:
            left = self._reading.left  # 探す前に見る。後だと、探し終えた後に読んだものまで含めてしまう
            saved = store.all()
            shown = [s for s in saved if period.has(s.name)]
            if query is not None:
                found = names_with(query, _saved_images(store, shown), self._texts)
                shown = [s for s in shown if s.name in found]
            return {
                "folder": str(store.root),
                "total": len(saved),
                "saved": [
                    {"name": s.name, "count": len(s.images), "cover": s.images[0] if s.images else None, "pdf": s.pdf}
                    for s in shown
                ],
                "left": left,
            }

        self._aside(reply, work)

    def _open_saved(self, args: dict[str, Any], reply: Reply) -> None:
        store = self._saved()
        self._aside(reply, lambda: {"images": store.open(args["saved"]).images})

    def _search(self, args: dict[str, Any], reply: Reply) -> None:
        """保存したものの中で、キーワードを含む画像。"""
        store = self._saved()

        def work() -> dict[str, object]:
            left = self._reading.left  # 探す前に見る。後だと、探し終えた後に読んだものまで含めてしまう
            period = _period(args)
            images = _saved_images(store, [s for s in store.all() if period.has(s.name)])
            hits = search(args["query"], images, self._texts)
            return {
                "folder": str(store.root),
                "hits": [{"folder": h.image.name, "image": h.image.path.name, "lines": h.lines} for h in hits],
                "left": left,
            }

        self._aside(reply, work)

    def _read_text(self, args: dict[str, Any], reply: Reply) -> None:
        """1枚の文字。まだ読み取っていなければ null。"""
        place = self._store if args["place"] == "session" else self._saved()
        path = place.named_image(args["folder"], args["image"])

        def work() -> dict[str, object]:
            key = self._texts.known_key(path)
            lines = None if key is None else self._texts.read(key)
            return {"lines": None if lines is None else [line.text for line in lines]}

        self._aside(reply, work)

    def _open_session(self, args: dict[str, Any], reply: Reply) -> None:
        self._require(self._capture is None and self._editing is None)

        def work() -> Work:
            opened = self._store.open(args["session"])
            opened.session.finish()
            self._store.save(opened.session)

            def after() -> None:
                self._editing = opened.session
                reply.done(**_shown_pages(opened.session, opened.unreadable))

            return after

        self._in_background(reply, work)

    def _delete_session(self, args: dict[str, Any], reply: Reply) -> None:
        self._delete(reply, lambda: self._store.delete(args["session"]))

    def _delete_saved(self, args: dict[str, Any], reply: Reply) -> None:
        store = self._saved()
        self._delete(reply, lambda: store.delete(args["saved"]))

    def _delete(self, reply: Reply, delete: Callable[[], None]) -> None:
        self._require(self._capture is None and self._editing is None)

        def work() -> Work:
            self._reading.stop()  # 読んでいるファイルがあると、ごみ箱に移せない
            try:
                delete()
            finally:
                self._reading.start()
            return reply.done

        self._in_background(reply, work)

    def _arrange(self, args: dict[str, Any], reply: Reply) -> None:
        session = self._edited()
        session.arrange(args["order"], args["selected"])
        self._store.save(session)
        reply.done()

    def _export(self, args: dict[str, Any], reply: Reply) -> None:
        """選んだものを、並べた順に書き出す。始めた時点の選択で書く。"""
        session = self._edited()
        self._require(self._exporting is None)
        images = [self._store.image_path(session.id, page.number) for page in session.pages if page.selected]
        pdf = PdfExporter(lambda path: self._texts.read(self._texts.key(path)))
        formats: list[Format] = [pdf, ImageExporter()]
        chosen = self._settings.current.export_folder
        if chosen is None:
            self._workspace.default_export.mkdir(parents=True, exist_ok=True)
        root = Path(chosen) if chosen else self._workspace.default_export

        def progress(done: int, total: int) -> None:
            self._channel.event("export_progress", done=done, total=total)

        def reading(done: int, total: int) -> None:
            self._channel.event("export_reading", done=done, total=total)

        def run() -> None:
            try:
                require_folder(root)  # 長く待った後で、保存先がないと知らせない
                self._reading.wait_for(images, self._closing, reading)
                folder = export(session.id, images, formats, root, progress)
            except Exception as error:  # noqa: BLE001 - 失敗も必ず返事にする
                failed = error
                self._post(lambda: self._end_export(lambda: reply.failed(failed)))
            else:
                self._post(
                    lambda: self._end_export(lambda: reply.done(folder=str(folder), without_text=pdf.without_text))
                )

        self._exporting = threading.Thread(target=run, name="export")
        self._exporting.start()

    def _end_export(self, answer: Work) -> None:
        self._exporting = None
        self._reading.refresh()
        answer()

    def _close_session(self, args: dict[str, Any], reply: Reply) -> None:
        self._edited()
        self._require(self._exporting is None)
        self._editing = None
        reply.done()

    def _picked(self) -> Place:
        if self._place is None:
            raise Failure("not_allowed_now")
        return self._place

    def _capturing(self) -> Capture:
        if self._capture is None:
            raise Failure("not_allowed_now")
        return self._capture

    def _edited(self) -> CaptureSession:
        if self._editing is None:
            raise Failure("not_allowed_now")
        return self._editing

    def _require(self, allowed: bool) -> None:
        if not allowed:
            raise Failure("not_allowed_now")


def _period(args: dict[str, Any]) -> Period:
    return Period(args["first"], args["last"])


def _saved_images(store: SavedStore, folders: list[Saved]) -> list[Image]:
    return [Image(store.named_image(folder.name, image), folder.name) for folder in folders for image in folder.images]


def _shown_pages(session: CaptureSession, unreadable: int) -> dict[str, object]:
    pages = [
        {"number": p.number, "source": p.source.value, "selected": p.selected, "duplicate_of": p.duplicate_of}
        for p in session.pages
    ]
    return {"session": session.id, "pages": pages, "unreadable": unreadable}


def open_reader() -> Reader:
    from infrastructure.ocr import TextReader  # 読むものがあるときだけ、部品を読み込む

    return TextReader(MODELS)


def take_stdout() -> Channel:
    """標準出力をやり取り専用にする。部品が書き込むものは標準エラーへ回す。"""
    private = os.fdopen(os.dup(1), "w", encoding="utf-8", newline="\n")
    os.dup2(2, 1)
    sys.stdout = sys.stderr
    return Channel(private)


def read_lines(engine: Engine, post: Callable[[Work], None]) -> None:
    try:
        for raw in sys.stdin.buffer:
            line = raw.decode("utf-8", errors="replace")
            post(lambda line=line: engine.handle(line))  # type: ignore[misc]
    finally:
        post(engine.close)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--home", type=Path, default=Path.home() / "ScreenCaptureBinder")  # 変えるのは確認のときだけ
    options = parser.parse_args()
    use_real_pixels()
    channel = take_stdout()
    root = tk.Tk()
    root.withdraw()
    works: queue.SimpleQueue[Work] = queue.SimpleQueue()
    engine = Engine(channel, Workspace(options.home), root, works.put)
    threading.Thread(target=read_lines, args=(engine, works.put), daemon=True).start()

    def poll() -> None:
        root.after(POLL_MS, poll)  # 途中で失敗しても、次の指示を受け取り続ける
        while not works.empty():
            work = works.get()
            work()
            if work == engine.close:
                return

    root.after(0, poll)
    root.mainloop()


if __name__ == "__main__":
    main()
