"""失敗の伝え方。文言は持たず、理由の名前だけを伝える（DSN-0151）。"""


class Failure(Exception):
    def __init__(self, name: str, **detail: object) -> None:
        super().__init__(name)
        self.name = name
        self.detail = detail
