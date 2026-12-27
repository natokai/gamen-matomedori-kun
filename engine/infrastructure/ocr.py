"""画像から文字を読み取る（DSN-0100）。PP-OCRv6の認識用のデータを、onnxruntimeで直接動かす。通信はしない。

前後の処理は、PaddleOCRとRapidOCR（Apache-2.0）の処理を元に、変更したもの（THIRD_PARTY_NOTICES.md）。
"""

import math
from pathlib import Path
from typing import Any

import cv2
import numpy as np
import onnxruntime
from numpy.typing import NDArray

from domain.text import Line, Point, in_reading_order

Pixels = NDArray[np.uint8]
Floats = NDArray[np.float32]

THREADS = 2  # ほかの作業の邪魔をしないよう、少なくする
LONGEST = 2000  # 文字の場所を探すときの、長い辺の画素。これより大きくしても精度は上がらない
SHORTEST = 736
CANDIDATES = 1000
BATCH = 6
HEIGHT = 48  # 認識用のデータが求める、1行の高さ


class TextReader:
    def __init__(self, models: Path) -> None:
        onnxruntime.disable_telemetry_events()
        options = onnxruntime.SessionOptions()
        options.intra_op_num_threads = THREADS
        options.inter_op_num_threads = 1
        options.log_severity_level = 4  # 記録は自分で残す
        options.enable_cpu_mem_arena = False  # 読み終えたら、メモリを返す
        options.add_session_config_entry("session.intra_op.allow_spinning", "0")
        self._find = self._open(models / "PP-OCRv6_det_small.onnx", options)
        self._recognize = self._open(models / "PP-OCRv6_rec_small.onnx", options)
        # 先頭は「文字なし」、末尾は空白
        self._characters = ["", *self._recognize.get_modelmeta().custom_metadata_map["character"].splitlines(), " "]
        self._run = onnxruntime.RunOptions()

    @staticmethod
    def _open(path: Path, options: Any) -> Any:
        return onnxruntime.InferenceSession(path, options, providers=["CPUExecutionProvider"])

    def cancel(self) -> None:
        """読んでいる途中でやめさせる。read は例外で終わり、このReaderはもう使えない。"""
        self._run.terminate = True

    def read(self, image: Pixels) -> list[Line]:
        boxes = self._boxes(image)
        cuts = [_cut(image, box) for box in boxes]
        texts = self._texts([cut for cut, _ in cuts])
        lines = [
            Line(text, _corners(box), vertical and len(text) > 1)
            for box, (_, vertical), text in zip(boxes, cuts, texts, strict=True)
            if text.strip()
        ]
        return in_reading_order(lines)

    def _infer(self, model: Any, data: Floats) -> Floats:
        output: Floats = model.run(None, {model.get_inputs()[0].name: data}, self._run)[0]
        return output

    def _boxes(self, image: Pixels) -> list[Floats]:
        """文字の行を囲む四角。"""
        height, width = image.shape[:2]
        scale = min(LONGEST / max(height, width), max(1.0, SHORTEST / min(height, width)))
        size = [max(32, round(side * scale / 32) * 32) for side in (width, height)]
        heat = self._infer(self._find, _normalized(cv2.resize(image, size))[None])[0, 0]
        mask = cv2.dilate((heat > 0.3).astype(np.uint8), np.ones((2, 2), np.uint8))
        contours, _ = cv2.findContours(mask, cv2.RETR_LIST, cv2.CHAIN_APPROX_SIMPLE)
        found = []
        for contour in contours[:CANDIDATES]:
            center, (w, h), angle = cv2.minAreaRect(contour)
            if min(w, h) < 3 or _score(heat, cv2.boxPoints((center, (w, h), angle))) < 0.5:
                continue
            wider = 1.6 * w * h / (w + h)  # 見つかるのは文字の中心の帯なので、文字全体が入るように広げる
            box = cv2.boxPoints((center, (w + wider, h + wider), angle))
            box = box * [width / size[0], height / size[1]]
            box = _clockwise(np.clip(box, 0, [width - 1, height - 1]).astype(np.float32))
            if min(np.linalg.norm(box[1] - box[0]), np.linalg.norm(box[3] - box[0])) > 3:
                found.append(box)
        return found

    def _texts(self, cuts: list[Pixels]) -> list[str]:
        """似た長さのものをまとめて読む。自信のないものは空にする。"""
        texts = [""] * len(cuts)
        order = sorted(range(len(cuts)), key=lambda index: cuts[index].shape[1] / cuts[index].shape[0])
        for start in range(0, len(order), BATCH):
            group = order[start : start + BATCH]
            widths = [math.ceil(HEIGHT * cuts[index].shape[1] / cuts[index].shape[0]) for index in group]
            batch = np.zeros((len(group), 3, HEIGHT, max(320, *widths)), np.float32)
            for row, (index, width) in enumerate(zip(group, widths, strict=True)):
                batch[row, :, :, :width] = _normalized(cv2.resize(cuts[index], (width, HEIGHT)))
            output = self._infer(self._recognize, batch)
            for row, index in enumerate(group):
                texts[index] = self._decode(output[row])
        return texts

    def _decode(self, output: Floats) -> str:
        best = output.argmax(axis=1)
        kept = (best != 0) & np.concatenate([[True], best[1:] != best[:-1]])  # 続けて出た同じ文字は1つにする
        if not kept.any() or output.max(axis=1)[kept].mean() < 0.5:
            return ""
        return "".join(self._characters[index] for index in best[kept])


def _normalized(image: Any) -> Floats:
    return np.asarray((image.astype(np.float32) / 255 - 0.5) / 0.5, np.float32).transpose(2, 0, 1)


def _score(heat: Floats, box: Any) -> float:
    left, top, width, height = cv2.boundingRect(box.astype(np.int32))
    left, top = max(0, left), max(0, top)
    part = heat[top : top + height, left : left + width]
    mask = np.zeros(part.shape, np.uint8)
    cv2.fillPoly(mask, [(box - [left, top]).astype(np.int32)], 1)
    return float(cv2.mean(part, mask)[0])


def _clockwise(box: Floats) -> Floats:
    """左上、右上、右下、左下の順にする。"""
    by_x = box[np.argsort(box[:, 0], kind="stable")]
    top_left, bottom_left = sorted(by_x[:2], key=lambda point: float(point[1]))
    top_right, bottom_right = sorted(by_x[2:], key=lambda point: float(point[1]))
    return np.array([top_left, top_right, bottom_right, bottom_left], np.float32)


def _corners(box: Floats) -> tuple[Point, Point, Point, Point]:
    a, b, c, d = ((round(float(x)), round(float(y))) for x, y in box)
    return a, b, c, d


def _cut(image: Pixels, box: Floats) -> tuple[Pixels, bool]:
    """1行を切り出す。縦に長いものは縦書きとみなし、横に倒す。"""
    width = max(1, int(max(np.linalg.norm(box[0] - box[1]), np.linalg.norm(box[2] - box[3]))))
    height = max(1, int(max(np.linalg.norm(box[0] - box[3]), np.linalg.norm(box[1] - box[2]))))
    target = np.array([[0, 0], [width, 0], [width, height], [0, height]], np.float32)
    turn = cv2.getPerspectiveTransform(box, target)
    cut = cv2.warpPerspective(image, turn, (width, height), flags=cv2.INTER_CUBIC, borderMode=cv2.BORDER_REPLICATE)
    vertical = height >= width * 1.5
    return np.asarray(np.rot90(cut) if vertical else cut, np.uint8), vertical
