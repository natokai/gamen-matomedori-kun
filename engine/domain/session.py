"""1回の撮影。ページの追加、選択、並べ替えの決まりは、すべてここで守る（DSN-0012）。"""

from collections.abc import Sequence
from dataclasses import dataclass
from enum import StrEnum

from domain.failure import Failure
from domain.region import Place


class Source(StrEnum):
    AUTO = "auto"
    MANUAL = "manual"
    RECOVERED = "recovered"


class State(StrEnum):
    CAPTURING = "capturing"
    PAUSED = "paused"
    FINISHED = "finished"


@dataclass
class Page:
    number: int
    source: Source
    selected: bool
    duplicate_of: int | None = None


class CaptureSession:
    def __init__(
        self,
        id: str,
        place: Place | None,
        state: State = State.CAPTURING,
        pages: Sequence[Page] = (),
        order: Sequence[int] | None = None,
    ) -> None:
        self.id = id
        self.place = place
        self.state = state
        self._pages = {page.number: page for page in pages}
        self._order = [page.number for page in pages] if order is None else list(order)
        if len(self._pages) != len(pages) or sorted(self._order) != sorted(self._pages):
            raise Failure("invalid_session")

    @property
    def pages(self) -> list[Page]:
        """並べた順のページ。"""
        return [self._pages[number] for number in self._order]

    @property
    def count(self) -> int:
        return len(self._pages)

    @property
    def last_number(self) -> int:
        return max(self._pages, default=0)

    def add_auto(self, number: int, same_as: int | None = None, sharper: bool = False) -> None:
        """自動で撮ったページを加える。同じ画面の組では、代表の1枚だけを選んでおく。

        same_as は同じ画面のページ。sharper は、別の画面に変わらないまま same_as より鮮明になったとき。
        """
        self._require_open()
        same = self._pages.get(same_as) if same_as is not None else None
        if same is None:
            self._add(Page(number, Source.AUTO, selected=True))
            return
        group = same.number if same.duplicate_of is None else same.duplicate_of
        # 代表より鮮明になったときだけ、代表を替える。戻ってきた画面（選択が外れているもの）では替えない
        self._add(Page(number, Source.AUTO, selected=sharper and same.selected, duplicate_of=group))
        if sharper:
            same.selected = False

    def add_manual(self, number: int) -> None:
        self._require_open()
        self._add(Page(number, Source.MANUAL, selected=True))

    def add_recovered(self, number: int) -> None:
        self._add(Page(number, Source.RECOVERED, selected=True))

    def arrange(self, order: Sequence[int], selected: Sequence[int]) -> None:
        """並び順と選択を、まとめて置き換える。"""
        if self.state is not State.FINISHED:
            raise Failure("not_allowed_now")
        if len(order) != len(self._pages) or set(order) != self._pages.keys():
            raise Failure("invalid_args")
        chosen = set(selected)
        if len(chosen) != len(selected) or not chosen <= self._pages.keys():
            raise Failure("invalid_args")
        self._order = list(order)
        for page in self._pages.values():
            page.selected = page.number in chosen

    def pause(self) -> None:
        self._require_open()
        self.state = State.PAUSED

    def resume(self) -> None:
        if self.state is not State.PAUSED or self.place is None:
            raise Failure("not_allowed_now")
        self.state = State.CAPTURING

    def finish(self) -> None:
        self.state = State.FINISHED

    def _require_open(self) -> None:
        if self.state is State.FINISHED:
            raise Failure("not_allowed_now")

    def _add(self, page: Page) -> None:
        if page.number in self._pages:
            raise Failure("invalid_session")
        self._pages[page.number] = page
        self._order.append(page.number)
