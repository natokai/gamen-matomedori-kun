# 他者の著作物

このリポジトリのコードは、次のものを除き、[MIT License](LICENSE) で公開しています。

| 場所 | 元にしたもの | 利用条件 |
|---|---|---|
| `app/windows/`（`runner/native_window.cpp`、`runner/native_window.h`、`runner/resources/app_icon.ico` を除く）、`app/analysis_options.yaml`、`app/.gitignore`、`app/.metadata` | [Flutter](https://github.com/flutter/flutter) のプロジェクトのひな形。一部を変更しています。Copyright 2014 The Flutter Authors | [BSD-3-Clause](licenses/Flutter.txt) |
| `engine/infrastructure/ocr.py` の、文字の場所を探す、切り出す、文字に直す処理 | [PaddleOCR](https://github.com/PaddlePaddle/PaddleOCR) と [RapidOCR](https://github.com/RapidAI/RapidOCR) の処理を元に、変更したものです。Copyright (c) 2020 PaddlePaddle Authors. All Rights Reserved. / Copyright (c) 2021 RapidOCR Authors. All rights reserved. | [Apache-2.0](licenses/RapidOCR.txt) |
| `licenses/bundled/` | アプリに同梱する部品の中に組み込まれたものの、利用条件の文。部品の配布物に入っていないため、配布元から取ったものです。 | それぞれの文のとおり |

`tools/setup.ps1` が取得する部品と認識用のデータは、このリポジトリに含みません。それぞれの利用条件に従います。
`tools/build.ps1` で作ったものには、これらの部品が入ります。利用条件は、一緒にできる `ライセンス.txt` にまとめます。漏れがあれば、ビルドは止まります。
