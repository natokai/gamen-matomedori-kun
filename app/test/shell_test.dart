import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screen_capture_binder/app.dart';
import 'package:screen_capture_binder/appearance.dart';
import 'package:screen_capture_binder/binder.dart';
import 'package:screen_capture_binder/focus.dart';
import 'package:screen_capture_binder/sidebar.dart';

import 'capture_test.dart' show begin, capturing, close, closeWindow, go, open, press;
import 'edit_test.dart' show editing, key, tabTo;
import 'fakes.dart';

void main() {
  testWidgets('アプリの名前は、サイドバーの1行に収まり、窓とexeの名前とそろっている', (tester) async {
    final desk = Desk();
    await open(tester, desk, size: const Size(1200, 800));
    final name = tester.renderObject<RenderParagraph>(find.text(appName));
    expect(name.size.height, lessThan(name.text.style!.fontSize! * 2));
    expect(File('windows/runner/main.cpp').readAsStringSync(), contains('L"$appName"'));
    for (final key in ['CompanyName', 'FileDescription', 'ProductName']) {
      expect(File('windows/runner/Runner.rc').readAsStringSync(), contains('VALUE "$key", "$appName"'));
    }
    await close(tester, desk);
  });

  testWidgets('大きな窓で始まり、サイドバーから、キーだけでどの画面へも移れる', (tester) async {
    final handle = tester.ensureSemantics();
    final desk = Desk();
    libraryAnswers(desk);
    await open(tester, desk, size: const Size(1200, 800));
    expect(desk.native.calls, ['editor']);
    for (final (label, screen) in [
      ('閲覧', Screen.library),
      ('撮影履歴', Screen.history),
      ('設定', Screen.settings),
      ('マニュアル', Screen.manual),
      ('注意事項', Screen.caution),
      ('撮影', Screen.capture),
    ]) {
      await tabTo(tester, find.text(label));
      await key(tester, LogicalKeyboardKey.enter);
      expect(desk.binder.screen.value, screen);
      expect(tester.getSemantics(find.widgetWithText(TextButton, label)), isSemantics(isSelected: true));
    }
    await close(tester, desk);
    handle.dispose();
  });

  testWidgets('撮り始める前に小さな操作バーになり、撮影中はサイドバーを出さない', (tester) async {
    final desk = Desk();
    var windowBeforeStart = '';
    desk.onCommand = (name) {
      if (name == 'start') {
        windowBeforeStart = desk.native.calls.last;
      }
    };
    await capturing(tester, desk);
    expect(windowBeforeStart, 'bar', reason: '大きな窓が、めくる相手や撮る範囲に重ならないように');
    expect(find.text('閲覧'), findsNothing);
    desk.answers['finish'] = success(pagesData(2));
    await press(tester, '完了');
    expect(find.text('閲覧'), findsOneWidget);
    expect(find.text('選択 2／2枚'), findsOneWidget);
    await close(tester, desk);
  });

  testWidgets('撮り始められなければ、大きな窓に戻って理由を示す', (tester) async {
    final desk = Desk();
    desk.answers['start'] = failure('page_window_missing');
    await open(tester, desk);
    await begin(tester);
    expect(desk.native.calls.last, 'editor');
    expect(find.text('閲覧'), findsOneWidget);
    expect(find.textContaining('ページ送りの対象が見つかりません'), findsOneWidget);
    await close(tester, desk);
  });

  testWidgets('編集中にサイドバーで移ると、変更を送り終えて閉じる。保存の途中は移れない', (tester) async {
    final desk = await editing(tester);
    libraryAnswers(desk);
    desk.answers['export'] = null;
    await tester.tap(find.text('PDFと画像を保存'));
    await tester.pump();
    expect(tester.widget<TextButton>(find.widgetWithText(TextButton, '閲覧')).onPressed, isNull);
    desk.engine.say({
      'v': 1,
      'id': desk.engine.written.last['id'],
      ...success({'folder': r'D:\講義\2026'}),
    });
    await tester.pumpAndSettle();
    await press(tester, 'すべて解除');
    await press(tester, '閲覧');
    expect([
      for (final command in desk.engine.written) command['cmd'],
    ], containsAllInOrder(['arrange', 'close_session']));
    expect(desk.binder.screen.value, Screen.library);
    await close(tester, desk);
  });

  testWidgets('外観は押すたびに順に替わり、画面と題名の帯の明暗が変わり、設定に残る', (tester) async {
    final desk = Desk()..echo = true;
    await open(tester, desk, size: const Size(1200, 800));
    Brightness shown() => Theme.of(tester.element(find.text('START'))).brightness;
    expect((shown(), desk.native.darkFrame), (Brightness.light, false));
    var now = 'システム';
    for (final (label, name, dark) in [('ライト', 'light', false), ('ダーク', 'dark', true), ('システム', 'system', false)]) {
      await press(tester, '外観：$now');
      expect((desk.sent('set_settings').last! as Json)['appearance'], name);
      expect((shown() == Brightness.dark, desk.native.darkFrame), (dark, dark));
      now = label;
    }
    await tester.tap(find.text('外観：システム'));
    await tester.tap(find.text('外観：システム'));
    await tester.pumpAndSettle();
    expect(find.text('外観：ダーク'), findsOneWidget, reason: '続けて2回押したら、2つ進む');
    await press(tester, '外観：ダーク');
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    expect((shown(), desk.native.darkFrame), (Brightness.dark, true), reason: 'システムなら、PCの設定に従う');
    await close(tester, desk);
  });

  testWidgets('前に選んだ外観は、Pythonの返事を待たずに出す', (tester) async {
    final desk = Desk(look: (appearance: 'dark', zoom: 100, window: null));
    await tester.pumpWidget(BinderApp(binder: desk.binder));
    expect(Theme.of(tester.element(find.text('START'))).brightness, Brightness.dark);
    await close(tester, desk);
  });

  test('外観と大きさだけを、設定のファイルから読む。読めなければ初めの値にする', () {
    final home = Directory.systemTemp.createTempSync('binder');
    addTearDown(() => home.deleteSync(recursive: true));
    expect(savedLook(home.path), defaultLook);
    final file = File('${home.path}\\履歴\\settings.json')..createSync(recursive: true);
    for (final (text, name, zoom) in [
      ('{"appearance":"dark"}', 'dark', 100),
      ('{"appearance":"light","zoom":150}', 'light', 150),
      ('{"appearance":"黒","zoom":125}', 'system', 125),
      ('{"appearance":1,"zoom":130}', 'system', 100),
      ('{"zoom":"150"}', 'system', 100),
      ('[]', 'system', 100),
      ('壊れた', 'system', 100),
    ]) {
      file.writeAsStringSync(text);
      expect(savedLook(home.path), (appearance: name, zoom: zoom, window: null), reason: text);
    }
  });

  testWidgets('前に閉じたときの窓で開き、閉じるときに、今の窓を設定に残す', (tester) async {
    final home = Directory.systemTemp.createTempSync('binder');
    addTearDown(() => home.deleteSync(recursive: true));
    const before = {'left': 10, 'top': 20, 'width': 1500, 'height': 1000, 'maximized': true};
    File('${home.path}\\履歴\\settings.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(jsonEncode({'window': before}));
    final desk = Desk(look: savedLook(home.path))..echo = true;
    await open(tester, desk);
    expect(desk.native.shown, [before]);
    desk.native.window = {...before, 'maximized': false};
    expect(await closeWindow(tester), AppExitResponse.exit);
    expect((desk.sent('set_settings').single! as Json)['window'], desk.native.window);
    expect(desk.engine.killed, isTrue);
  });

  testWidgets('窓の大きさを残せなくても、閉じられる', (tester) async {
    for (final reply in [failure('save_failed'), null]) {
      final desk = Desk();
      await open(tester, desk);
      desk.answers['set_settings'] = reply;
      final answer = tester.binding.handleRequestAppExit();
      await tester.pump(const Duration(seconds: 3));
      expect(await answer, AppExitResponse.exit);
      expect(desk.engine.killed, isTrue);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('操作している場所の枠は、キーで操作している間だけ出す', (tester) async {
    final desk = Desk();
    await open(tester, desk, size: const Size(1200, 800));
    int rings() => tester
        .widgetList<DecoratedBox>(find.descendant(of: find.byType(FocusRing), matching: find.byType(DecoratedBox)))
        .where(
          (box) => switch (box.decoration) {
            ShapeDecoration(shape: RoundedRectangleBorder(:final side)) =>
              side.width == FocusRing.width && side.style == BorderStyle.solid,
            _ => false,
          },
        )
        .length;
    expect(rings(), 0, reason: '開いたときは出さない');
    await press(tester, '撮影設定');
    await go(tester, '設定');
    expect(rings(), 0, reason: 'マウスで押しても出さない');
    await key(tester, LogicalKeyboardKey.tab);
    expect(rings(), 1);
    await press(tester, 'PDFと画像の保存先');
    expect(rings(), 0, reason: 'マウスに持ち替えたら消す');
    await close(tester, desk);
  });
}
