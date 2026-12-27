import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screen_capture_binder/binder.dart';

import 'capture_test.dart' show capturing, close, go, open, press;
import 'edit_test.dart' show editing;
import 'fakes.dart';

/// マウスの「戻る」か「進む」を、画面の真ん中で押す。
Future<void> side(WidgetTester tester, int button) async {
  await tester.tapAt(tester.getCenter(find.byType(MaterialApp)), buttons: button, kind: PointerDeviceKind.mouse);
  await tester.pumpAndSettle();
}

Future<void> back(WidgetTester tester) => side(tester, kBackMouseButton);
Future<void> forward(WidgetTester tester) => side(tester, kForwardMouseButton);

Future<void> openPictures(WidgetTester tester) async {
  await tester.tap(find.text('画像を表示').first);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('閲覧で、マウスの「戻る」と「進む」で、一覧、画像の並び、拡大を行き来できる', (tester) async {
    final desk = Desk();
    libraryAnswers(desk);
    await open(tester, desk, size: const Size(1200, 800));
    await go(tester, '閲覧');
    await back(tester);
    await forward(tester);
    expect(find.text('閲覧'), findsNWidgets(2), reason: '戻る先も進む先もなければ、何もしない');
    await openPictures(tester);
    await tester.tap(find.byType(Image).at(1));
    await tester.pumpAndSettle();
    expect(find.text('2／3'), findsOneWidget);
    await back(tester);
    expect(find.text('2／3'), findsNothing);
    expect(find.byType(GridView), findsOneWidget);
    await back(tester);
    expect(find.text('画像を表示'), findsNWidgets(2));
    await forward(tester);
    expect(find.byType(GridView), findsOneWidget);
    await forward(tester);
    expect(find.text('2／3'), findsOneWidget, reason: '見ていた画像を開く');

    await tester.tap(find.byTooltip('戻る'));
    await tester.pumpAndSettle();
    await forward(tester);
    expect(find.text('2／3'), findsOneWidget, reason: '「←」で戻っても、進める');
    await back(tester);
    await back(tester);
    await openPictures(tester);
    await forward(tester);
    expect(find.byType(GridView), findsOneWidget, reason: '新しく開いたら、前に離れたところへは進まない');
    await close(tester, desk);
  });

  testWidgets('削除したものへは進まない。確認の窓を出している間は、働かない', (tester) async {
    final desk = Desk();
    libraryAnswers(desk);
    await open(tester, desk, size: const Size(1200, 800));
    await go(tester, '閲覧');
    await openPictures(tester);
    await back(tester);
    await tester.tap(find.widgetWithText(OutlinedButton, '削除').first);
    await tester.pumpAndSettle();
    await forward(tester);
    expect(desk.sent('open_saved'), hasLength(1));
    await tester.tap(find.widgetWithText(FilledButton, '削除'));
    await tester.pumpAndSettle();
    await forward(tester);
    expect(desk.sent('open_saved'), hasLength(1));
    await close(tester, desk);
  });

  testWidgets('編集でも行き来でき、ほかの画面では編集へ進まない。戻るときは変更を送り終える', (tester) async {
    final desk = Desk();
    libraryAnswers(desk);
    desk.answers['open_session'] = success(pagesData(4));
    await open(tester, desk, size: const Size(1200, 800));
    await go(tester, '撮影履歴');
    await tester.tap(find.text('編集').first);
    await tester.pumpAndSettle();
    await press(tester, 'すべて解除');
    final third = tester.getCenter(find.text('3'));
    await tester.tapAt(third);
    await tester.pump(kDoubleTapMinTime);
    await tester.tapAt(third);
    await tester.pumpAndSettle();
    expect(find.text('3／4'), findsOneWidget);
    await back(tester);
    expect(find.text('3／4'), findsNothing);
    await back(tester);
    expect(desk.binder.screen.value, Screen.history);
    expect([
      for (final command in desk.engine.written) command['cmd'],
    ], containsAllInOrder(['arrange', 'close_session']));
    await go(tester, '設定');
    await forward(tester);
    expect(desk.binder.screen.value, Screen.settings);
    await go(tester, '撮影履歴');
    await forward(tester);
    expect(desk.binder.screen.value, Screen.edit);
    await forward(tester);
    expect(find.text('3／4'), findsOneWidget);
    await close(tester, desk);
  });

  testWidgets('撮影の画面から開いた編集にも進める。開けなければ、理由を示す', (tester) async {
    final desk = await editing(tester);
    await back(tester);
    expect(desk.binder.screen.value, Screen.capture);
    await forward(tester);
    expect(desk.binder.screen.value, Screen.edit);
    await back(tester);
    desk.answers['open_session'] = failure('internal_error');
    await forward(tester);
    expect(desk.binder.screen.value, Screen.capture);
    expect(find.textContaining('予期しないエラー'), findsOneWidget);
    await close(tester, desk);
  });

  testWidgets('保存の途中と、撮影中は戻らない', (tester) async {
    final desk = await editing(tester);
    desk.answers['export'] = null;
    await tester.tap(find.text('PDFと画像を保存'));
    await tester.pump();
    await back(tester);
    expect(desk.binder.screen.value, Screen.edit);
    await close(tester, desk);
    await tester.pumpWidget(const SizedBox());

    final bar = await capturing(tester, Desk());
    await back(tester);
    expect(bar.sent('finish'), isEmpty);
    expect(find.text('撮影中　0枚'), findsOneWidget);
    await close(tester, bar);
  });
}
