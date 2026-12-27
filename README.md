# <img src="docs/icon.svg" width="40" alt=""> 画面まとめ撮りクン

画面が切り替わった瞬間だけを撮り、重複を除いて、PDFと画像にまとめるWindows 11用のアプリです。

*Gamen Matomedori-kun: a Windows 11 app that captures the screen only when it changes, removes duplicates, and binds the captures into a searchable PDF. It works entirely offline.*

オンライン講義やウェビナー、ページ形式の資料などを、何度もスクリーンショットで撮る手間を減らすために作りました。

## できること

- **自動で撮影:** 選んだ範囲の表示が変わり、落ち着いたところで1枚撮ります。ボタンやキーで、手動でも撮れます。
- **重複の除外:** 同じ画面は1枚だけを選んだ状態にします。撮った画像は残るので、選び直せます。
- **自動ページ送り:** ページをめくりながら撮影し、最後のページで止まります。
- **編集と書き出し:** 選択と並べ替えをして、1つのPDFと連番のPNGに保存します。
- **文字の検索:** 画像の中の日本語と英語を読み取り、アプリの中でもPDFでも検索できます。
- **外部と通信しない:** 撮影から文字の読み取りまで、すべてPCの中で行います。

## 開発の状況

版は1.0.0です。すぐに使える形のzipは、[Releases](../../releases) にあります。

- 撮影、編集、書き出し、閲覧、検索まで動きます。
- 実際の講義やビデオ通話での撮り漏れの数は、まだ測っていません。大事なものを撮るときは、先に短く試してください。

## 使う前に

- 撮影を禁止しているアプリ、サービス、コンテンツは、撮影しないでください。撮影が防止されている画面は、対象にしていません。
- 講義や配信では、主催者の決まりに従ってください。
- 撮ったものの利用や共有には、著作権者の許諾が必要なことがあります。
- 撮影範囲に映ったものは、メールや通知なども含めて保存されます。共有する前に、内容を確認してください。

## 自分でビルドする

### 必要なもの

- Windows 11、PowerShell 7
- [Flutter](https://docs.flutter.dev/) 3.41.4
- Visual Studio（「C++によるデスクトップ開発」を入れたもの）
- [Python install manager](https://docs.python.org/3/using/windows.html)（`pymanager` コマンドを使います）

### 手順

リポジトリのフォルダで、PowerShell 7から順に実行します。

```powershell
# Python、部品、文字の認識用のデータを、このフォルダの中に取得し、Flutterの準備をする（通信します）
./tools/setup.ps1

# アプリとzipを作る。最後に、できた場所を表示する
./tools/build.ps1
```

できたzipを展開し、`screen_capture_binder.exe` で起動します。使い方は、アプリの「マニュアル」にあります。

コードの検査とテストは、`./tools/check.ps1` でまとめて行います（脆弱性の確認のために通信します）。

## しくみ

画面をFlutter、撮影と文字の読み取りをPythonで作り、2つを標準入出力でつないでいます。

## ライセンス

[MIT License](LICENSE) です。Copyright (c) 2026 [natokai](https://github.com/natokai)

無保証です。元にした他者のコードは [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) に示しています。
ビルドしたものには、他者の部品が入ります。その利用条件は、一緒にできる `ライセンス.txt` にあります。配るときは、それぞれの利用条件に従ってください。
