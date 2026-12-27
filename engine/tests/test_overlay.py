import itertools
import random

from domain.region import MIN_SIZE, Region
from infrastructure.overlay import middle, moved, pulled_in

RIGHT_MONITOR = Region(3840, 0, 1920, 1080)


def test_choosing_by_keys_begins_in_the_middle_of_the_monitor() -> None:
    assert middle(RIGHT_MONITOR) == Region(4320, 270, 960, 540)


def test_mouse_cannot_leave_the_monitor() -> None:
    assert pulled_in(RIGHT_MONITOR, 4000, 500) == ((4000, 500), False)
    assert pulled_in(RIGHT_MONITOR, 3000, -50) == ((3840, 0), True)
    assert pulled_in(RIGHT_MONITOR, 9999, 1079) == ((5760, 1079), True)


def test_keys_never_make_a_region_outside_the_monitor() -> None:
    choose = random.Random(1)
    region = Region(4000, 100, 400, 300)
    blocked_ever = False
    for _ in range(5000):
        across, down = choose.choice([(1, 0), (-1, 0), (0, 1), (0, -1)])
        step = choose.choice([1, 30, 400])
        region, blocked = moved(region, RIGHT_MONITOR, across * step, down * step, choose.random() < 0.5)
        blocked_ever |= blocked
        assert RIGHT_MONITOR.contains(region)
    assert blocked_ever


def test_keys_move_and_resize_by_the_step() -> None:
    region = Region(4000, 100, 400, 300)
    assert moved(region, RIGHT_MONITOR, 30, 0, resize=False) == (Region(4030, 100, 400, 300), False)
    assert moved(region, RIGHT_MONITOR, 0, -1, resize=True) == (Region(4000, 100, 400, 299), False)
    small = Region(4000, 100, MIN_SIZE, MIN_SIZE)
    assert moved(small, RIGHT_MONITOR, -30, 0, resize=True) == (small, False)


def test_blocked_only_at_the_edge() -> None:
    corner = Region(3840, 0, 1920, 1080)
    for (across, down), resize in itertools.product([(1, 0), (0, 1)], [True, False]):
        assert moved(corner, RIGHT_MONITOR, across, down, resize) == (corner, True)
