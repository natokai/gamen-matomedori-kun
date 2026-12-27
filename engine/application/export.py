"""書き出す。形式を増やすときは、Format の形の部品を1つ足す（DSN-0009）。"""

import shutil
from collections.abc import Callable, Sequence
from pathlib import Path
from typing import Protocol

from domain.failure import Failure
from infrastructure.log import record


class Format(Protocol):
    def write(self, images: Sequence[Path], folder: Path, name: str, on_page: Callable[[], None]) -> None:
        """images を順に書く。1枚終わるごとに on_page を呼ぶ。"""


def export(
    id: str,
    images: Sequence[Path],
    formats: Sequence[Format],
    root: Path,
    on_progress: Callable[[int, int], None],
) -> Path:
    """仮の名前のフォルダに全部書き終えてから、正しい名前に変える。失敗したら、仮のフォルダだけを消す。"""
    if not images:
        raise Failure("not_allowed_now")
    require_folder(root)
    partial = root / f"{id}.書き出し中"
    try:
        if partial.exists():
            shutil.rmtree(partial)  # 前に途中で落ちたときの残り
        partial.mkdir()
    except OSError as error:
        record("export_folder", error)
        raise Failure("export_folder_unavailable", folder=str(root)) from error
    steps = 0  # 形式ごとに1枚ずつ数える

    def on_page() -> None:
        nonlocal steps
        steps += 1
        if steps % len(formats) == 0:
            on_progress(steps // len(formats), len(images))

    try:
        name = _free_name(root, id)
        for form in formats:
            form.write(images, partial, name, on_page)
        partial.rename(root / name)
    except Exception as error:
        record("export", error)
        shutil.rmtree(partial, onexc=lambda _call, _path, leftover: record("discard_export", leftover))
        raise Failure("export_failed") from error
    return root / name


def require_folder(root: Path) -> None:
    if not root.is_dir():
        raise Failure("export_folder_unavailable", folder=str(root))


def _free_name(root: Path, id: str) -> str:
    """同じ撮影をもう一度書き出すときは、前のものを上書きしない。"""
    name, number = id, 1
    while (root / name).exists():
        number += 1
        name = f"{id}_{number}"
    return name
