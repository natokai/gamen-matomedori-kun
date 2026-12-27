from domain.text import Line, Searchable, in_reading_order, words_of


def line(text: str, left: int, top: int, right: int, bottom: int, vertical: bool = False) -> Line:
    return Line(text, ((left, top), (right, top), (right, bottom), (left, bottom)), vertical)


def test_vertical_columns_are_read_from_the_right_after_the_heading() -> None:
    lines = [
        line("二列目", 100, 50, 120, 500, True),
        line("三列目の短い終わり", 60, 50, 80, 120, True),
        line("一列目", 140, 50, 160, 480, True),
        line("下の段", 140, 600, 160, 900, True),
        line("右の見出し", 300, 12, 400, 32),
        line("左の見出し", 0, 10, 100, 30),
    ]
    assert [found.text for found in in_reading_order(lines)] == [
        "左の見出し", "右の見出し", "一列目", "二列目", "三列目の短い終わり", "下の段",
    ]  # fmt: skip


def test_search_ignores_width_case_and_spaces_and_needs_every_word() -> None:
    text = Searchable(
        [line("第3章 認証とＯＡｕｔｈ", 0, 0, 1, 1), line("利用者が", 0, 1, 1, 2), line("本人か", 0, 2, 1, 3)]
    )
    assert text.find(words_of("第３章認証")) == ["第3章 認証とＯＡｕｔｈ"]
    assert text.find(words_of("oauth　利用者")) == ["第3章 認証とＯＡｕｔｈ", "利用者が"]
    assert text.find(words_of("者が本人")) == ["利用者が", "本人か"], "行をまたいでも見つかる"
    assert text.find(words_of("oauth 認可")) is None
    assert words_of(" 　") == []
