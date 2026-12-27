"""画面上の場所。単位は、拡大率をかけた後の実際の画素。"""

from dataclasses import dataclass

from domain.failure import Failure

MIN_SIZE = 32


@dataclass(frozen=True)
class Region:
    left: int
    top: int
    width: int
    height: int

    def __post_init__(self) -> None:
        if any(type(value) is not int for value in (self.left, self.top, self.width, self.height)):
            raise Failure("invalid_region")
        if self.width < MIN_SIZE or self.height < MIN_SIZE:
            raise Failure("invalid_region")

    @property
    def right(self) -> int:
        return self.left + self.width

    @property
    def bottom(self) -> int:
        return self.top + self.height

    def contains(self, other: Region) -> bool:
        return (
            self.left <= other.left
            and self.top <= other.top
            and other.right <= self.right
            and other.bottom <= self.bottom
        )


@dataclass(frozen=True)
class Monitor:
    name: str
    area: Region
    scale: float


@dataclass(frozen=True)
class Place:
    """撮る場所。範囲は、1枚のモニターの中に限る（FR-0008）。"""

    monitor: Monitor
    region: Region

    def __post_init__(self) -> None:
        if not self.monitor.area.contains(self.region):
            raise Failure("region_spans_monitors")
