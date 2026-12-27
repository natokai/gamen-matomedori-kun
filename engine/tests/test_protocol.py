import json
from pathlib import Path

import pytest

import protocol
from domain.failure import Failure

SAMPLES = [
    json.loads(line)
    for line in (Path(__file__).parents[2] / "protocol" / "samples.jsonl").read_text("utf-8").splitlines()
]
WINDOW = {"left": 0, "top": 0, "width": 1500, "height": 1000, "maximized": False}


def test_every_sample_command_is_accepted_and_every_command_has_a_sample() -> None:
    commands = [s for s in SAMPLES if "cmd" in s]
    parsed = [protocol.parse(json.dumps(s, ensure_ascii=False)) for s in commands]
    assert [(c.id, c.name, c.args) for c in parsed] == [(s["id"], s["cmd"], s["args"]) for s in commands]
    assert {c.name for c in parsed} == protocol.COMMANDS.keys()


def test_replies_and_events_have_the_shape_of_the_samples() -> None:
    ok, bad = (s for s in SAMPLES if "ok" in s)
    assert json.loads(protocol.done(7, {})) == ok
    assert json.loads(protocol.failed(7, Failure("disk_full", saved=12))) == bad
    for sample in (s for s in SAMPLES if "event" in s):
        assert json.loads(protocol.event(sample["event"], sample["data"])) == sample


@pytest.mark.parametrize(
    ("line", "id", "name"),
    [
        ("壊れた行", None, "invalid_args"),
        ("[]", None, "invalid_args"),
        ('{"v":1,"cmd":"ping","args":{}}', None, "invalid_args"),
        ('{"v":1,"id":true,"cmd":"ping","args":{}}', None, "invalid_args"),
        ('{"v":2,"id":1,"cmd":"ping","args":{}}', 1, "version_mismatch"),
        ('{"v":1,"id":1,"cmd":"format_disk","args":{}}', 1, "unknown_command"),
        ('{"v":1,"id":1,"cmd":["ping"],"args":{}}', 1, "unknown_command"),
        ('{"v":1,"id":1,"cmd":"ping","args":{},"extra":1}', 1, "invalid_args"),
        ('{"v":1,"id":1,"cmd":"ping","args":{"extra":1}}', 1, "invalid_args"),
        ('{"v":1,"id":1,"cmd":"ping"}', 1, "invalid_args"),
        ('{"v":1,"id":1,"cmd":"hello","args":{}}', 1, "invalid_args"),
        ('{"v":1,"id":1,"cmd":"export","args":{"quality":"light"}}', 1, "invalid_args"),
        ('{"v":1,"id":1,"cmd":"arrange","args":{"order":[1,"2"],"selected":[]}}', 1, "invalid_args"),
        ('{"v":1,"id":1,"cmd":"start","args":{"turn_pages":1}}', 1, "invalid_args"),
        ('{"v":1,"id":1,"cmd":"list_saved","args":{"query":null,"first":"2026-02-30","last":null}}', 1, "invalid_args"),
        ('{"v":1,"id":1,"cmd":"list_saved","args":{"query":null,"first":"20261225","last":null}}', 1, "invalid_args"),
        ('{"v":1,"id":1,"cmd":"arrange","args":{"order":[true],"selected":[]}}', 1, "invalid_args"),
    ],
)
def test_bad_lines_are_rejected_with_a_reason(line: str, id: int | None, name: str) -> None:
    with pytest.raises(protocol.BadLine) as caught:
        protocol.parse(line)
    assert (caught.value.id, caught.value.failure.name) == (id, name)


@pytest.mark.parametrize(
    ("name", "good", "bad"),
    [
        ("automatic", [True, False], [0, 1, "true", None]),
        ("max_pages", [None, 1, 10000], [0, 10001, -1, 1.5, "10", True]),
        ("turn_direction", ["right", "left", "up", "down"], ["", "上", None]),
        ("appearance", ["system", "light", "dark"], ["", "black", None]),
        ("zoom", [50, 100, 200], [49, 201, 1.5, "100", True, None]),
        (
            "window",
            [None, WINDOW, {**WINDOW, "left": -3840, "maximized": True}],
            [
                {},
                [0, 0, 1500, 1000],
                {**WINDOW, "width": 0},
                {**WINDOW, "top": 1.5},
                {**WINDOW, "left": 100_001},
                {**WINDOW, "maximized": 1},
                {**WINDOW, "name": "x"},
            ],
        ),
    ],
)
def test_settings_outside_the_choices_are_rejected(name: str, good: list[object], bad: list[object]) -> None:
    sample = next(s for s in SAMPLES if s.get("cmd") == "set_settings")
    for value in good:
        line = json.dumps({**sample, "args": {**sample["args"], name: value}})
        assert protocol.parse(line).args[name] == value
    for value in bad:
        line = json.dumps({**sample, "args": {**sample["args"], name: value}})
        with pytest.raises(protocol.BadLine):
            protocol.parse(line)
