import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screen_capture_binder/binder.dart';
import 'package:screen_capture_binder/widgets.dart';

import 'capture_test.dart' show close, go, open, openPreparing, press;
import 'edit_test.dart' show key, tabTo;
import 'fakes.dart';
import 'history_test.dart' show expectSameLayout, rows;

/// 閲覧を開く。初めは一覧で出るので、[pictures] なら画像に切り替える。
Future<Desk> reading(WidgetTester tester, {Desk? desk, bool pictures = true}) async {
  final made = desk ?? Desk();
  if (desk == null) {
    libraryAnswers(made);
  }
  await open(tester, made, size: const Size(1200, 800));
  await go(tester, '閲覧');
  if (pictures) {
    await press(tester, '画像');
  }
  return made;
}

/// 画面に出ている画像のファイル。
Set<String> shown(WidgetTester tester) => {
  for (final image in tester.widgetList<Image>(find.byType(Image)))
    if (image.image case ResizeImage(imageProvider: FileImage(:final File file)) || FileImage(:final File file))
      file.path,
};

void main() {
  testWidgets('保存先にあるものを、キーだけで開いて見られる。フォルダは選ばせない', (tester) async {
    final desk = await reading(tester);
    expect(find.text(r'保存先：C:\home\正式版'), findsOneWidget);
    expect(shown(tester), {r'C:\home\正式版\2026-12-25_100000_2\画像\001.png', r'C:\home\正式版\2026-12-24_090000\画像\001.png'});
    await tabTo(tester, find.byType(GridView));
    await key(tester, LogicalKeyboardKey.enter);
    expect(desk.sent('open_saved'), [
      {'saved': '2026-12-25_100000_2'},
    ]);
    expect(shown(tester), hasLength(3));
    await tabTo(tester, find.byType(GridView));
    await key(tester, LogicalKeyboardKey.arrowRight);
    await key(tester, LogicalKeyboardKey.enter);
    expect(find.text('2／3'), findsOneWidget);
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(shown(tester), {r'C:\home\正式版\2026-12-25_100000_2\画像\003.png'});
    await key(tester, LogicalKeyboardKey.escape);
    await key(tester, LogicalKeyboardKey.enter);
    expect(find.text('3／3'), findsOneWidget, reason: '戻った後も、見ていた1枚を操作できる');
    await key(tester, LogicalKeyboardKey.escape);
    await key(tester, LogicalKeyboardKey.escape);
    expect(find.text(r'保存先：C:\home\正式版'), findsOneWidget);
    await close(tester, desk);
  });

  testWidgets('保存先が空なら、撮影履歴にあることを示す', (tester) async {
    final desk = Desk();
    libraryAnswers(desk);
    desk.answers['list_saved'] = savedData([], folder: r'D:\講義');
    await reading(tester, desk: desk);
    expect(find.textContaining('保存データはありません。撮影データは「撮影履歴」'), findsOneWidget);
    await close(tester, desk);
  });

  testWidgets('保存先が使えなければ、理由を示し、設定へ移れる', (tester) async {
    final desk = Desk();
    libraryAnswers(desk);
    desk.answers['list_saved'] = failure('export_folder_unavailable', {'folder': 'E:/抜いたUSB'});
    await reading(tester, desk: desk, pictures: false);
    expect(find.textContaining('E:/抜いたUSB'), findsOneWidget);
    await press(tester, '設定を開く');
    expect(desk.binder.screen.value, Screen.settings);
    await close(tester, desk);
  });

  testWidgets('一覧を出した後になくなったものは、理由を示して一覧から除く', (tester) async {
    final desk = await reading(tester);
    desk.answers['open_saved'] = failure('saved_missing');
    desk.answers['list_saved'] = savedData([]);
    await press(tester, '2026-12-24 09:00:00　1枚');
    expect(find.textContaining('保存データが見つかりません'), findsOneWidget);
    expect(find.text('2026-12-24 09:00:00　1枚'), findsNothing);
    await close(tester, desk);
  });

  testWidgets('保存先のリンクで場所を開き、PDFのリンクでPDFだけを渡す。開けなければ理由を示す', (tester) async {
    final desk = await reading(tester);
    expect(find.text('フォルダを開く'), findsNothing);
    final link = tester.widget<Text>(find.text(r'保存先：C:\home\正式版'));
    expect(link.style!.decoration, TextDecoration.underline);
    expect(HSLColor.fromColor(link.style!.color!).hue, inInclusiveRange(200, 260), reason: '青い文字');
    await press(tester, r'保存先：C:\home\正式版');
    expect(desk.native.calls.last, r'open C:\home\正式版');
    await press(tester, 'PDFを開く');
    expect(desk.native.calls.last, r'pdf C:\home\正式版\2026-12-25_100000_2\2026-12-25_100000_2.pdf');
    await press(tester, '2026-12-25 10:00:00（2）　3枚');
    desk.native.opens = false;
    await press(tester, 'PDFを開く');
    expect(find.textContaining('PDFを開けませんでした'), findsOneWidget);
    await press(tester, r'保存先：C:\home\正式版\2026-12-25_100000_2');
    expect(find.textContaining('フォルダを開けませんでした'), findsOneWidget);
    await close(tester, desk);
  });

  testWidgets('PDFだけが残っていても、一覧に出して開ける', (tester) async {
    final desk = Desk();
    libraryAnswers(desk);
    desk.answers['list_saved'] = savedData([
      {'name': '2026-12-24_090000', 'count': 0, 'cover': null, 'pdf': true},
    ], folder: r'D:\講義');
    await reading(tester, desk: desk);
    expect(find.text('画像なし'), findsOneWidget);
    await press(tester, 'PDFを開く');
    expect(desk.native.calls.last, r'pdf D:\講義\2026-12-24_090000\2026-12-24_090000.pdf');
    await close(tester, desk);
  });

  testWidgets('準備が終わる前に開いても失敗と示さず、準備ができたら出す', (tester) async {
    final desk = Desk();
    libraryAnswers(desk);
    desk.answers['hello'] = null;
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final hello = success({'workspace': r'C:\home\履歴', 'interrupted': null, ...settingsData});
    await openPreparing(tester, desk);
    await go(tester, '閲覧');
    expect(find.text('読み込み中です。'), findsOneWidget);
    desk.engine.say({'v': 1, 'id': desk.engine.written.last['id'], ...hello});
    await tester.pumpAndSettle();
    expect(find.text(r'保存先：C:\home\正式版'), findsOneWidget);
    await close(tester, desk);
  });

  testWidgets('画像と一覧を切り替えられる。一覧は並べ替えられ、画面を移っても覚えている', (tester) async {
    final desk = await reading(tester, pictures: false);
    expect(tester.getCenter(find.text('一覧')).dx, lessThan(tester.getCenter(find.text('画像')).dx));
    expect(find.byType(GridView), findsNothing);
    expect(rows(tester), ['12-25 10', '12-24 09']);
    expectSameLayout(tester, button: '画像を表示');
    await tester.tap(find.text('枚数'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('枚数'));
    await tester.pumpAndSettle();
    expect(rows(tester), ['12-24 09', '12-25 10']);
    await go(tester, '設定');
    await go(tester, '閲覧');
    expect(rows(tester), ['12-24 09', '12-25 10']);
    await press(tester, 'PDFを開く');
    expect(desk.native.calls.last, startsWith('pdf '));
    await tester.tap(find.text('画像を表示').last);
    await tester.pumpAndSettle();
    expect(shown(tester), hasLength(3));
    expect(find.byType(TextField), findsNothing, reason: '中の画像の画面には、検索を置かない');
    expect(find.text('閉じる'), findsNothing);
    final title = tester.getRect(find.textContaining('　3枚'));
    expect(tester.getRect(find.byTooltip('戻る')).right, lessThanOrEqualTo(title.left), reason: '日付の左に置く');
    await tester.tap(find.byTooltip('戻る'));
    await tester.pumpAndSettle();
    expect(rows(tester), ['12-24 09', '12-25 10']);
    await press(tester, '画像');
    expect(find.byType(GridView), findsOneWidget);
    await close(tester, desk);
  });

  testWidgets('画像の隅のごみ箱、一覧の削除、Deleteキーで、確認してから削除する', (tester) async {
    final desk = await reading(tester);
    final bin = find.byTooltip('2026-12-25 10:00:00（2）を削除');
    final picture = tester.getRect(find.byType(Image).first);
    expect(picture.contains(tester.getCenter(bin)), isTrue);
    expect(tester.getSize(bin).width, lessThan(picture.width / 5), reason: '画像の邪魔をしない');
    await tester.tap(bin);
    await tester.pumpAndSettle();
    expect(find.text('正式版の削除'), findsOneWidget);
    expect(desk.sent('open_saved'), isEmpty, reason: '下の画像を開かない');
    await press(tester, 'キャンセル');
    expect(desk.sent('delete_saved'), isEmpty);

    desk.answers['delete_saved'] = failure('trash_failed');
    await tabTo(tester, find.byType(GridView));
    await key(tester, LogicalKeyboardKey.delete);
    await press(tester, '削除');
    expect(find.textContaining('削除を中止しました'), findsOneWidget);
    expect(find.byType(PictureTile), findsNWidgets(2));

    desk.answers['delete_saved'] = ok;
    await press(tester, '一覧');
    desk.answers['list_saved'] = savedData([
      {'name': '2026-12-24_090000', 'count': 1, 'cover': '001.png', 'pdf': false},
    ]);
    await tester.tap(find.widgetWithText(OutlinedButton, '削除').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '削除'));
    await tester.pumpAndSettle();
    expect(desk.sent('delete_saved').last, {'saved': '2026-12-25_100000_2'});
    expect(find.textContaining('ごみ箱に移動しました'), findsOneWidget);
    expect(find.text('2026-12-25 10:00:00（2）'), findsNothing);
    await close(tester, desk);
  });
}
