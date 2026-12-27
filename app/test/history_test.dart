import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screen_capture_binder/binder.dart';

import 'capture_test.dart' show close, go, open, press;
import 'edit_test.dart' show key, tabTo;
import 'fakes.dart';

const _all = [
  {'session': '2026-12-25_100000', 'count': 4, 'pdf': '2026-12-25_100000_2'},
  {'session': '2026-12-25_080000', 'count': 12, 'pdf': null},
  {'session': '2026-12-24_070000', 'count': 9, 'pdf': null},
  {'session': '2026-12-23_090000', 'count': null, 'pdf': null},
];

Future<Desk> history(WidgetTester tester, {Desk? desk, Size size = const Size(1200, 800), double text = 1}) async {
  final made = desk ?? Desk();
  made.answers.putIfAbsent('list_sessions', () => sessionsData(_all));
  await open(tester, made, size: size, text: text);
  await go(tester, '撮影履歴');
  return made;
}

/// 上から順の、日時。
List<String> rows(WidgetTester tester) {
  final texts = find.textContaining(RegExp(r'^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d'));
  final found = [
    for (final element in texts.evaluate())
      (tester.getTopLeft(find.byElementPredicate((e) => e == element)).dy, (element.widget as Text).data!),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final (_, text) in found) text.substring(5, 13)];
}

Finder header(String label) => find.ancestor(of: find.text(label), matching: find.byType(TextButton));

/// 閲覧と撮影履歴で、見出しの順と、行の操作の並びをそろえる。
void expectSameLayout(WidgetTester tester, {required String button}) {
  final heads = [
    for (final label in ['日時', 'リンク', '枚数']) tester.getCenter(header(label)).dx,
  ];
  expect(heads, [...heads]..sort());
  final first = tester.getRect(find.widgetWithText(OutlinedButton, button).first);
  final delete = tester.getRect(find.widgetWithText(OutlinedButton, '削除').first);
  expect(first.top, delete.top, reason: '横に並べる');
  expect(first.right, lessThan(delete.left));
}

void main() {
  testWidgets('新しい順の表で始まり、見出しで並べ替えられる', (tester) async {
    final desk = await history(tester);
    expect(rows(tester), ['12-25 10', '12-25 08', '12-24 07', '12-23 09']);
    expectSameLayout(tester, button: '編集');
    await tester.tap(header('日時'));
    await tester.pumpAndSettle();
    expect(rows(tester), ['12-23 09', '12-24 07', '12-25 08', '12-25 10']);
    await tester.tap(header('枚数'));
    await tester.pumpAndSettle();
    expect(rows(tester), ['12-25 08', '12-24 07', '12-25 10', '12-23 09'], reason: '数の大きさで並べる');
    await tester.tap(header('リンク'));
    await tester.pumpAndSettle();
    expect(rows(tester), ['12-25 10', '12-25 08', '12-24 07', '12-23 09'], reason: '同じ値の中は、新しい順');
    await close(tester, desk);
  });

  testWidgets('PDFがあれば、いちばん新しいものを開ける。なければPDF未作成と示す', (tester) async {
    final desk = await history(tester);
    expect(find.text('PDF未作成'), findsNWidgets(3));
    await press(tester, 'PDFを開く');
    expect(desk.native.calls.last, r'pdf C:\home\正式版\2026-12-25_100000_2\2026-12-25_100000_2.pdf');
    desk.native.opens = false;
    await press(tester, 'PDFを開く');
    expect(find.textContaining('PDFを開けませんでした'), findsOneWidget);
    await close(tester, desk);
  });

  testWidgets('保存先が使えず、PDFがあるか分からないときは、未作成とは示さない', (tester) async {
    final desk = Desk();
    desk.answers['list_sessions'] = sessionsData([
      {'session': '2026-12-25_100000', 'count': 4, 'pdf': null},
    ], folder: null);
    await history(tester, desk: desk);
    expect(find.text('確認不可'), findsOneWidget);
    expect(find.text('PDF未作成'), findsNothing);
    await close(tester, desk);
  });

  testWidgets('条件に合う撮影と件数を出す。まだ読んでいない画像があれば示す', (tester) async {
    final desk = await history(tester);
    expect(find.text('4件'), findsOneWidget);
    desk.answers['list_sessions'] = sessionsData([_all.first], total: 4, left: 3);
    desk.event('reading', {'left': 3, 'unreadable': 0});
    await tester.enterText(find.widgetWithText(TextField, '画像中のキーワード'), '認証');
    await press(tester, '検索');
    expect(rows(tester), ['12-25 10']);
    expect(find.text('1件／全4件'), findsOneWidget);
    expect(find.text('文字認識の処理待ちが3枚あります。'), findsOneWidget);
    desk.answers['list_sessions'] = sessionsData([], total: 4);
    await press(tester, '検索');
    expect(find.text('条件に一致する撮影データはありません。'), findsOneWidget);
    await press(tester, '条件をクリア');
    expect(find.text('撮影データはありません。'), findsOneWidget);
    expect(desk.sent('open_session'), isEmpty, reason: '検索しただけで、編集を開かない');
    await close(tester, desk);
  });

  testWidgets('編集と削除は右端に並ぶ。新しい版で作った撮影は編集できず、理由が出る。編集から戻れる', (tester) async {
    final desk = await history(tester);
    final edits = find.text('編集');
    expect(edits, findsNWidgets(4));
    expect(tester.getRect(find.widgetWithText(OutlinedButton, '削除').first).right, closeTo(1200 - 24, 1));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(edits.last));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('新しいバージョンのアプリで作成されています'), findsOneWidget);
    await mouse.removePointer();
    expect(tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, '編集').last).onPressed, isNull);

    desk.answers['open_session'] = success(pagesData(4));
    await tester.tap(edits.at(1));
    await tester.pumpAndSettle();
    expect(desk.sent('open_session'), [
      {'session': '2026-12-25_080000'},
    ]);
    expect(desk.binder.screen.value, Screen.edit);
    await tester.tap(find.byTooltip('戻る'));
    await tester.pumpAndSettle();
    expect(desk.binder.screen.value, Screen.history);
    await close(tester, desk);
  });

  testWidgets('消す前に小さな確認を出す。やめると消さず、消した撮影は勧めない', (tester) async {
    final desk = Desk(interrupted: {'session': '2026-12-25_100000', 'count': 3});
    desk.answers['list_sessions'] = sessionsData([
      {'session': '2026-12-25_100000', 'count': 3, 'pdf': null},
    ]);
    await history(tester, desk: desk);
    await tabTo(tester, find.text('削除'));
    for (final give in [LogicalKeyboardKey.enter, LogicalKeyboardKey.escape]) {
      await key(tester, LogicalKeyboardKey.enter);
      expect(find.text('撮影データの削除'), findsOneWidget);
      expect(find.text('2026-12-25 10:00:00　3枚'), findsOneWidget);
      expect(find.textContaining('ごみ箱に移動します。'), findsOneWidget);
      await key(tester, give); // 最初に選んでいるのは「キャンセル」
      expect(find.text('撮影データの削除'), findsNothing);
    }
    expect(desk.sent('delete_session'), isEmpty);

    desk.answers['delete_session'] = failure('trash_failed');
    await press(tester, '削除');
    await tester.tap(find.widgetWithText(FilledButton, '削除'));
    await tester.pumpAndSettle();
    expect(find.textContaining('削除を中止しました'), findsOneWidget);
    expect(find.text('削除'), findsOneWidget);

    desk.answers['delete_session'] = ok;
    desk.answers['list_sessions'] = sessionsData([]);
    await press(tester, '削除');
    await tester.tap(find.widgetWithText(FilledButton, '削除'));
    await tester.pumpAndSettle();
    expect(desk.sent('delete_session').last, {'session': '2026-12-25_100000'});
    expect(find.textContaining('2026-12-25 10:00:00の撮影データをごみ箱に移動しました'), findsOneWidget);
    expect(find.text('撮影データはありません。'), findsOneWidget);
    await go(tester, '撮影');
    expect(find.text('編集を再開'), findsNothing);
    await close(tester, desk);
  });

  testWidgets('動きを減らす設定では、確認を動かさずに出す', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    final desk = await history(tester);
    await tester.tap(find.text('削除').first);
    await tester.pump();
    await tester.pump();
    final fade = tester.widget<FadeTransition>(
      find.ancestor(of: find.text('撮影データの削除'), matching: find.byType(FadeTransition)).first,
    );
    expect(fade.opacity.value, 1);
    await tester.pumpAndSettle();
    await close(tester, desk);
  });

  testWidgets('件数が多くても、見えている行だけを作り、見出しは動かない', (tester) async {
    final desk = Desk();
    desk.answers['list_sessions'] = sessionsData([
      for (var n = 0; n < 500; n++) {'session': '2026-12-25_100000_${n + 2}', 'count': 1, 'pdf': '2026-12-25_100000_2'},
    ]);
    await history(tester, desk: desk);
    expect(find.text('削除').evaluate().length, lessThan(30));
    final place = tester.getTopLeft(find.text('日時'));
    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('日時')), place);
    await close(tester, desk);
  });

  testWidgets('狭いところで文字を2倍にしても、確認を含めて欠けない', (tester) async {
    final handle = tester.ensureSemantics();
    final desk = await history(tester, size: const Size(900, 800), text: 2);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('削除').first);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(textContrastGuideline));
    await close(tester, desk);
    handle.dispose();
  });
}
