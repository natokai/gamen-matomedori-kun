import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screen_capture_binder/focus.dart';
import 'package:screen_capture_binder/theme.dart';
import 'package:screen_capture_binder/widgets.dart';
import 'package:screen_capture_binder/zoom.dart';

import 'capture_test.dart' show capturing, close, go, open, press;
import 'copy_test.dart' show copied, drag, watchClipboard;
import 'edit_test.dart' show editing, key;
import 'fakes.dart';

// 右クリックの一覧の形は、最初に作った見た目の設定で決まる。このファイルは、すべてWindowsとして動かす
final _windows = TargetPlatformVariant.only(TargetPlatform.windows);

Future<void> _ctrl(WidgetTester tester, LogicalKeyboardKey pressed) =>
    key(tester, pressed, held: LogicalKeyboardKey.controlLeft);

Finder _scrollable(Finder list) => find.descendant(of: list, matching: find.byType(Scrollable)).first;

/// [at] の上で、ホイールを1つ回す。
Future<void> _wheel(WidgetTester tester, Finder at, double dy, {bool ctrl = false}) async {
  if (ctrl) {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  }
  final mouse = TestPointer(1, PointerDeviceKind.mouse)..hover(tester.getCenter(at));
  await tester.sendEventToBinding(mouse.scroll(Offset(0, dy)));
  if (ctrl) {
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  }
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Ctrl＋「＋」「－」「0」で、アプリ全体の大きさが変わり、設定に残る', (tester) async {
    final desk = Desk()..echo = true;
    await open(tester, desk, size: const Size(1200, 800));
    final button = find.widgetWithText(FilledButton, 'START');
    final before = tester.getRect(button);
    for (final (pressed, zoom) in [
      (LogicalKeyboardKey.semicolon, 110),
      (LogicalKeyboardKey.equal, 125),
      (LogicalKeyboardKey.numpadAdd, 150),
      (LogicalKeyboardKey.minus, 125),
      (LogicalKeyboardKey.numpadSubtract, 110),
      (LogicalKeyboardKey.digit0, 100),
      (LogicalKeyboardKey.minus, 90),
    ]) {
      await _ctrl(tester, pressed);
      expect(tester.getRect(button).height / before.height, moreOrLessEquals(zoom / 100, epsilon: 0.01));
      expect((desk.sent('set_settings').last! as Json)['zoom'], zoom);
    }
    await key(tester, LogicalKeyboardKey.minus);
    expect(desk.binder.zoom.value, 90, reason: 'Ctrlがなければ変えない');
    for (var i = 0; i < 12; i++) {
      await _ctrl(tester, LogicalKeyboardKey.semicolon);
    }
    expect(desk.binder.zoom.value, 200);
    await close(tester, desk);
  }, variant: _windows);

  testWidgets('Ctrl＋ホイールでも変わり、一覧は動かない。ホイールだけなら、一覧だけが動く', (tester) async {
    final desk = Desk()..echo = true;
    desk.answers['list_sessions'] = sessionsData([
      for (var n = 0; n < 50; n++) {'session': '2026-12-25_100000_${n + 2}', 'count': 1, 'pdf': null},
    ]);
    await open(tester, desk, size: const Size(1200, 800));
    await go(tester, '撮影履歴');
    double top() => tester.state<ScrollableState>(_scrollable(find.byType(ListView))).position.pixels;
    await _wheel(tester, find.byType(ListView), 100);
    expect((top(), desk.binder.zoom.value), (100, 100));
    for (final (dy, zoom) in [(-100.0, 110), (-100.0, 125), (100.0, 110), (100.0, 100), (100.0, 90)]) {
      await _wheel(tester, find.byType(ListView), dy, ctrl: true);
      expect((top(), desk.binder.zoom.value), (100, zoom));
      expect((desk.sent('set_settings').last! as Json)['zoom'], zoom);
    }
    await _wheel(tester, find.text('撮影履歴').first, -100, ctrl: true);
    expect(desk.binder.zoom.value, 100, reason: 'サイドバーの上でも同じ');
    await close(tester, desk);
  }, variant: _windows);

  testWidgets('大きく見ている画像の上のCtrl＋ホイールでは、画像だけが変わる', (tester) async {
    final desk = await editing(tester);
    await key(tester, LogicalKeyboardKey.enter);
    final viewer = find.byType(InteractiveViewer);
    await _wheel(tester, viewer, -100, ctrl: true);
    expect(tester.widget<InteractiveViewer>(viewer).transformationController!.value.entry(0, 0), 1.5);
    expect(desk.binder.zoom.value, 100);
    await _wheel(tester, find.text('認識テキスト'), -100, ctrl: true);
    expect(desk.binder.zoom.value, 110, reason: '画像の外では、アプリ全体');
    await close(tester, desk);
  }, variant: _windows);

  testWidgets('撮影中に大きさを変えると、操作バーの窓も合わせて変わる', (tester) async {
    final desk = await capturing(tester, Desk());
    final (width, height) = desk.native.barSizes.last;
    await _ctrl(tester, LogicalKeyboardKey.semicolon);
    await _ctrl(tester, LogicalKeyboardKey.semicolon);
    expect(desk.native.barSizes.last.$1, width * 1.25);
    expect(desk.native.barSizes.last.$2, greaterThan(height));
    await close(tester, desk);
  }, variant: _windows);

  testWidgets('いちばん大きくしても小さくしても、どの画面もはみ出さず、操作できる', (tester) async {
    for (final zoom in [200, 50]) {
      final desk = Desk(look: (appearance: 'system', zoom: zoom, window: null));
      libraryAnswers(desk);
      await open(tester, desk, size: const Size(1200, 800));
      for (final screen in ['閲覧', '撮影履歴', '設定', 'マニュアル', '注意事項', '撮影']) {
        await go(tester, screen);
        expect(tester.takeException(), isNull, reason: '$zoom% $screen');
      }
      await close(tester, desk);
      await tester.pumpWidget(const SizedBox());
    }
  }, variant: _windows);

  for (final zoom in [50, 100, 150]) {
    testWidgets('$zoom%でスクロールした後も、なぞった文字がそのままコピーされる', (tester) async {
      watchClipboard(tester);
      final desk = Desk(look: (appearance: 'system', zoom: zoom, window: null));
      tester.view.physicalSize = const Size(900, 500);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: themeOf(Brightness.light),
          builder: (_, child) => KeyUse(
            child: Zoom(binder: desk.binder, child: child!),
          ),
          home: ScrollPage(title: '題名', children: [for (var n = 1; n <= 90; n++) Text('$n行目の文')]),
        ),
      );
      tester.state<ScrollableState>(find.byType(Scrollable).first).position.jumpTo(300);
      await tester.pumpAndSettle();
      final target = [for (var n = 1; n <= 90; n++) n].firstWhere((n) => tester.getRect(find.text('$n行目の文')).top > 150);
      await drag(tester, find.text('$target行目の文'));
      await _ctrl(tester, LogicalKeyboardKey.keyC);
      expect(copied(tester), '$target行目の文');
      await tester.pumpWidget(const SizedBox());
      desk.binder.dispose();
    }, variant: _windows);
  }

  testWidgets('拡大した一覧でも、スクロールした後に、なぞった文字がそのままコピーされる', (tester) async {
    watchClipboard(tester);
    final desk = Desk(look: (appearance: 'system', zoom: 150, window: null));
    desk.answers['list_sessions'] = sessionsData([
      for (var n = 10; n < 60; n++) {'session': '2026-12-25_1000$n', 'count': 1, 'pdf': null},
    ]);
    await open(tester, desk, size: const Size(1800, 1000));
    await go(tester, '撮影履歴');
    tester.state<ScrollableState>(_scrollable(find.byType(ListView))).position.jumpTo(600);
    await tester.pumpAndSettle();
    final text = [
      for (var n = 10; n < 60; n++) '2026-12-25 10:00:$n',
    ].firstWhere((text) => find.text(text).hitTestable().evaluate().isNotEmpty);
    await drag(tester, find.text(text));
    await _ctrl(tester, LogicalKeyboardKey.keyC);
    expect(copied(tester), text);
    await close(tester, desk);
  }, variant: _windows);

  testWidgets('拡大していても、右クリックの一覧とプルダウンは、押した場所に出る', (tester) async {
    final desk = Desk(look: (appearance: 'system', zoom: 150, window: null));
    libraryAnswers(desk);
    await open(tester, desk, size: const Size(1200, 1000));
    final box = tester.getRect(find.widgetWithText(OutlinedButton, '標準'));
    await press(tester, '標準');
    final item = tester.getRect(find.widgetWithText(MenuItemButton, '低（大きな変化のみ）'));
    expect(item.left, moreOrLessEquals(box.left, epsilon: 3));
    expect(item.width, moreOrLessEquals(box.width, epsilon: 6));
    expect(item.top, inInclusiveRange(box.bottom - 12, box.bottom + 12));
    await key(tester, LogicalKeyboardKey.escape);
    await go(tester, '設定');
    final at = tester.getCenter(find.text(r'C:\home\正式版'));
    await tester.tapAt(at, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    final menu = tester.getRect(find.widgetWithText(DesktopTextSelectionToolbarButton, 'すべて選択'));
    expect(menu.left, moreOrLessEquals(at.dx, epsilon: 3));
    expect(menu.top, inInclusiveRange(at.dy, at.dy + 80));
    await press(tester, 'すべて選択');
    await go(tester, '閲覧');
    final field = tester.getCenter(find.widgetWithText(TextField, '画像中のキーワード'));
    await tester.enterText(find.widgetWithText(TextField, '画像中のキーワード'), '認証');
    await tester.tapAt(field, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    final first = tester.getRect(find.byType(DesktopTextSelectionToolbarButton).first);
    expect(first.left, moreOrLessEquals(field.dx, epsilon: 3));
    expect(first.top, inInclusiveRange(field.dy, field.dy + 20));
    await close(tester, desk);
  }, variant: _windows);
}
