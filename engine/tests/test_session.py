import itertools

import pytest

from domain.failure import Failure
from domain.region import Monitor, Place, Region
from domain.session import CaptureSession, Page, Source, State

MONITOR = Monitor("A", Region(0, 0, 1920, 1080), 1.0)
PLACE = Place(MONITOR, Region(0, 0, 800, 600))


def new() -> CaptureSession:
    return CaptureSession("2026-12-25_100000", PLACE)


def selected(session: CaptureSession) -> list[int]:
    return [page.number for page in session.pages if page.selected]


def test_a_new_screen_is_selected() -> None:
    session = new()
    session.add_auto(1)
    session.add_auto(2)
    assert selected(session) == [1, 2]


def test_sharper_screen_takes_over_and_the_blurred_one_stays_unselected() -> None:
    session = new()
    session.add_auto(1)
    session.add_auto(2, same_as=1, sharper=True)
    session.add_auto(3, same_as=2, sharper=True)
    assert selected(session) == [3]
    assert [page.duplicate_of for page in session.pages] == [None, 1, 1]


def test_coming_back_keeps_the_first_one_even_if_it_gets_sharper() -> None:
    session = new()
    session.add_auto(1)
    session.add_auto(2)
    session.add_auto(3, same_as=1)
    session.add_auto(4, same_as=3, sharper=True)
    assert selected(session) == [1, 2]
    assert [page.duplicate_of for page in session.pages] == [None, None, 1, 1]


def test_one_screen_never_has_zero_or_two_representatives() -> None:
    """「より鮮明」「戻ってきた」「手動」「別の画面」を、どの順に起こしても1枚だけが選ばれる。"""
    for steps in itertools.product(("sharper", "back", "manual", "other"), repeat=5):
        session = new()
        session.add_auto(1)
        last, away = 1, False
        for number, step in enumerate(steps, 2):
            if step == "sharper" and not away:
                session.add_auto(number, same_as=last, sharper=True)
                last = number
            elif step in ("sharper", "back"):
                session.add_auto(number, same_as=1)
                last, away = number, False
            elif step == "manual":
                session.add_manual(number)
            else:
                session.add_auto(number)
                away = True
        group = [p for p in session.pages if p.source is Source.AUTO and (p.duplicate_of or p.number) == 1]
        assert sum(page.selected for page in group) == 1, steps
        assert all(page.selected for page in session.pages if page.source is Source.MANUAL)


def test_same_as_a_page_that_was_not_saved_counts_as_new() -> None:
    session = new()
    session.add_auto(2, same_as=1, sharper=True)
    assert selected(session) == [2]


def test_arrange_replaces_everything_or_nothing() -> None:
    session = new()
    for number in (1, 2, 3):
        session.add_auto(number)
    with pytest.raises(Failure, match="not_allowed_now"):
        session.arrange([3, 2, 1], [1])
    session.finish()
    session.arrange([3, 1, 2], [2, 3])
    for order, chosen in (([1, 2], []), ([1, 2, 2], []), ([1, 2, 4], []), ([1, 2, 3], [4]), ([1, 2, 3], [1, 1])):
        with pytest.raises(Failure, match="invalid_args"):
            session.arrange(order, chosen)
    assert [page.number for page in session.pages] == [3, 1, 2]
    assert selected(session) == [3, 2]


def test_nothing_is_added_automatically_after_the_end() -> None:
    session = new()
    session.finish()
    with pytest.raises(Failure, match="not_allowed_now"):
        session.add_auto(1)
    with pytest.raises(Failure, match="not_allowed_now"):
        session.resume()


def test_cannot_resume_without_a_region() -> None:
    session = CaptureSession("2026-12-25_100000", None, State.PAUSED)
    with pytest.raises(Failure, match="not_allowed_now"):
        session.resume()


def test_broken_contents_are_rejected() -> None:
    page = Page(1, Source.AUTO, True)
    for pages, order in (([page, page], [1, 1]), ([page], []), ([page], [2])):
        with pytest.raises(Failure, match="invalid_session"):
            CaptureSession("2026-12-25_100000", PLACE, pages=pages, order=order)


@pytest.mark.parametrize("values", [(0, 0, 31, 100), (0, 0, 100, 0), (0, 0, -5, 100), (0.5, 0, 100, 100)])
def test_wrong_regions_cannot_be_made(values: tuple[int, int, int, int]) -> None:
    with pytest.raises(Failure, match="invalid_region"):
        Region(*values)


def test_region_stays_inside_one_monitor() -> None:
    Place(MONITOR, Region(1820, 980, 100, 100))
    with pytest.raises(Failure, match="region_spans_monitors"):
        Place(MONITOR, Region(1821, 980, 100, 100))
