import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screen_capture_binder/app.dart';
import 'package:screen_capture_binder/binder.dart';
import 'package:screen_capture_binder/capture/capture_model.dart';
import 'package:screen_capture_binder/engine_client.dart';
import 'package:screen_capture_binder/theme.dart';

import 'edit_test.dart' show key, tabTo;
import 'fakes.dart';

Future<void> open(WidgetTester tester, Desk desk, {Size size = const Size(760, 400), double text = 1}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = text;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  await tester.pumpWidget(BinderApp(binder: desk.binder));
  await desk.client.launch();
  await tester.pumpAndSettle();
}

/// Pythonの最初の返事を待っているところまで。
Future<void> openPreparing(WidgetTester tester, Desk desk) async {
  await tester.pumpWidget(BinderApp(binder: desk.binder));
  unawaited(desk.client.launch());
  await tester.pump();
  await tester.pump();
}

Future<void> press(WidgetTester tester, String label) async {
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

/// サイドバーで画面を移る。
Future<void> go(WidgetTester tester, String label) async {
  await tester.tap(find.widgetWithText(TextButton, label));
  await tester.pumpAndSettle();
}

/// 「START」を押して範囲を選び、操作バーの「START」を押して、数え終えるまで待つ。
Future<void> begin(WidgetTester tester) async {
  await press(tester, 'START');
  await press(tester, 'START');
  await tester.pump(const Duration(seconds: countdown));
  await tester.pumpAndSettle();
}

/// 窓の「閉じる」を押す。
Future<AppExitResponse> closeWindow(WidgetTester tester) async {
  final answer = tester.binding.handleRequestAppExit();
  await tester.pumpAndSettle();
  return answer;
}

/// 生存の確認の時計を止めて、テストを終える。
Future<void> close(WidgetTester tester, Desk desk) async {
  await desk.client.close();
  await tester.pumpAndSettle();
}

Future<Desk> capturing(WidgetTester tester, Desk desk) async {
  await open(tester, desk);
  await begin(tester);
  desk.state('capturing', 0);
  await tester.pumpAndSettle();
  return desk;
}

void main() {
  testWidgets('範囲を選ぶと「START」を待ち、押すと3つ数えてから撮り始める', (tester) async {
    final desk = Desk();
    await open(tester, desk);
    await press(tester, 'START');
    expect(desk.native.calls, ['editor', 'bar', 'allow 42', 'front', 'bar']);
    expect(desk.sent('select_region'), hasLength(1));
    expect(find.text('今すぐ撮影'), findsNothing);
    await tester.pump(const Duration(seconds: 10));
    expect(find.text('「START」を押すと、3秒後に撮影を開始します'), findsOneWidget, reason: '押すまで数えない');
    await press(tester, 'START');
    expect(find.text('START'), findsNothing);
    for (final left in [3, 2, 1]) {
      expect(find.text('$left秒後に撮影を開始します'), findsOneWidget);
      expect(desk.sent('start'), isEmpty);
      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, '今すぐ撮影')).onPressed, isNull);
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.pumpAndSettle();
    expect(desk.sent('start'), [
      {'turn_pages': false},
    ]);
    await close(tester, desk);
  });

  testWidgets('数えている間の秒数だけを、赤い文字で示す。どの外観でも、色の差が足りる', (tester) async {
    for (final (appearance, brightness) in [('light', Brightness.light), ('dark', Brightness.dark)]) {
      final desk = Desk(settings: {'appearance': appearance}, look: (appearance: appearance, zoom: 100, window: null));
      await open(tester, desk);
      Color? color(String text) => tester.widget<Text>(find.textContaining(text)).style!.color;
      await press(tester, 'START');
      expect(color('「START」を押すと'), isNot(warningRed(brightness)));
      await press(tester, 'START');
      expect(color('3秒後に撮影を開始します'), warningRed(brightness));
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      await closeWindow(tester);
      await close(tester, desk);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('範囲を選ぶ間は「START」を押せず、選ばずにやめたら、撮影の画面に戻る', (tester) async {
    final desk = Desk();
    desk.answers['select_region'] = null;
    await open(tester, desk);
    await press(tester, 'START');
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'START')).onPressed, isNull);
    desk.engine.say({
      'v': 1,
      'id': desk.engine.written.last['id'],
      ...success({'selected': false}),
    });
    await tester.pumpAndSettle();
    expect(desk.sent('start'), isEmpty);
    expect(desk.native.calls.where((call) => call != 'front').last, 'editor');
    expect(find.text('撮影設定'), findsOneWidget);
    await close(tester, desk);
  });

  testWidgets('数えている間は、どのボタンも押せず、操作バーを押しても数え続けて撮り始める', (tester) async {
    final desk = Desk();
    await open(tester, desk);
    await press(tester, 'START');
    await press(tester, 'START');
    bool allowed(String label) => tester
        .widget<ButtonStyleButton>(find.ancestor(of: find.text(label), matching: find.bySubtype<ButtonStyleButton>()))
        .enabled;
    const buttons = ['今すぐ撮影', '一時停止', '完了'];
    for (final label in buttons) {
      expect(allowed(label), isFalse, reason: label);
      await press(tester, label);
      expect(find.text('3秒後に撮影を開始します'), findsOneWidget, reason: label);
    }
    await tester.tap(find.text('3秒後に撮影を開始します'));
    await tester.pumpAndSettle();
    expect(desk.sent('start'), isEmpty);
    await tester.pump(const Duration(seconds: countdown));
    await tester.pumpAndSettle();
    expect(desk.sent('start'), hasLength(1));
    for (final command in ['snap', 'pause', 'finish', 'drop_region']) {
      expect(desk.sent(command), isEmpty, reason: command);
    }
    desk.state('capturing', 0);
    await tester.pumpAndSettle();
    for (final label in buttons) {
      expect(allowed(label), isTrue, reason: label);
    }
    await close(tester, desk);
  });

  testWidgets('手動だけで撮るときは、数えている間も「一時停止」を出さない', (tester) async {
    final desk = Desk(settings: {'automatic': false});
    await open(tester, desk);
    await press(tester, 'START');
    await press(tester, 'START');
    expect(find.text('3秒後に撮影を開始します'), findsOneWidget);
    expect(find.text('一時停止'), findsNothing);
    await closeWindow(tester);
    await close(tester, desk);
  });

  testWidgets('キーだけで「START」を押せる。数えている間のキーでは止まらない', (tester) async {
    final desk = Desk();
    await open(tester, desk);
    await press(tester, 'START');
    await tabTo(tester, find.text('START'));
    await key(tester, LogicalKeyboardKey.enter);
    expect(find.text('3秒後に撮影を開始します'), findsOneWidget);
    for (final pressed in [
      LogicalKeyboardKey.altLeft,
      LogicalKeyboardKey.tab,
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.space,
      LogicalKeyboardKey.escape,
    ]) {
      await tester.sendKeyEvent(pressed);
      await tester.pumpAndSettle();
      expect(find.text('3秒後に撮影を開始します'), findsOneWidget, reason: '$pressed');
    }
    await tester.pump(const Duration(seconds: countdown));
    await tester.pumpAndSettle();
    expect(desk.sent('start'), hasLength(1));
    await close(tester, desk);
  });

  testWidgets('範囲を選んだ後は「START」と「撮影範囲を変更」だけを出し、選び直しても、やめても「START」を待つ', (tester) async {
    final desk = Desk();
    await open(tester, desk);
    await press(tester, 'START');
    for (final hidden in ['一時停止', '完了', '今すぐ撮影']) {
      expect(find.text(hidden), findsNothing, reason: hidden);
    }
    desk.answers['select_region'] = null;
    await press(tester, '撮影範囲を変更');
    for (final button in [find.widgetWithText(FilledButton, 'START'), find.widgetWithText(OutlinedButton, '撮影範囲を変更')]) {
      expect(tester.widget<ButtonStyleButton>(button).onPressed, isNull, reason: '選び終えるまで押せない');
    }
    desk.engine.say({
      'v': 1,
      'id': desk.engine.written.last['id'],
      ...success({'selected': true}),
    });
    await tester.pumpAndSettle();
    expect(find.text('「START」を押すと、3秒後に撮影を開始します'), findsOneWidget);
    expect(desk.sent('select_region'), hasLength(2));
    desk.answers['select_region'] = failure('internal_error');
    await press(tester, '撮影範囲を変更');
    expect(find.textContaining('予期しないエラー'), findsOneWidget);
    await press(tester, 'START');
    expect(find.text('3秒後に撮影を開始します'), findsOneWidget, reason: '選び直せなくても、前の範囲で撮り始められる');
    expect(find.text('撮影範囲を変更'), findsNothing);
    expect(desk.sent('drop_region'), isEmpty);
    await closeWindow(tester);
    await close(tester, desk);
  });

  testWidgets('撮り始める前に窓を閉じると、数えている間でも、撮らずに撮影の画面へ戻る', (tester) async {
    final desk = Desk();
    await open(tester, desk);
    await press(tester, 'START');
    expect(await closeWindow(tester), AppExitResponse.cancel);
    expect(find.text('撮影設定'), findsOneWidget);
    expect(desk.sent('drop_region'), hasLength(1), reason: '範囲の枠を消す');
    await press(tester, 'START');
    await press(tester, 'START');
    expect(await closeWindow(tester), AppExitResponse.cancel);
    expect(find.text('撮影設定'), findsOneWidget);
    expect(desk.sent('drop_region'), hasLength(2));
    await tester.pump(const Duration(seconds: 10));
    expect(desk.sent('start'), isEmpty);
    expect(desk.sent('finish'), isEmpty);
    await close(tester, desk);
  });

  testWidgets('数えている間にPythonが落ちたら、撮り始めなかったことを知らせる', (tester) async {
    final desk = Desk(engines: 2);
    await open(tester, desk);
    await press(tester, 'START');
    await press(tester, 'START');
    desk.engine.crash();
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(desk.sent('start'), isEmpty);
    expect(find.textContaining('撮影を開始できませんでした'), findsOneWidget);
    expect(find.text('撮影設定'), findsOneWidget);
    await close(tester, desk);
  });

  testWidgets('大きさを変えている間は、前後の中身を出さない', (tester) async {
    final desk = Desk();
    await open(tester, desk);
    final seen = <String, (bool, bool)>{};
    desk.native.onCall = (name) =>
        seen[name] = (find.text('撮影設定').evaluate().isNotEmpty, find.text('撮影範囲を変更').evaluate().isNotEmpty);
    await press(tester, 'START');
    expect(seen['bar'], isNotNull);
    desk.native.calls.clear();
    await closeWindow(tester);
    expect(seen['editor'], (false, false));
    await close(tester, desk);
  });

  testWidgets('操作バーは、初めから中身の高さで開き、撮り始めて撮影中になるまで、大きさを変えない', (tester) async {
    for (final zoom in [100, 150]) {
      final desk = Desk(look: (appearance: 'system', zoom: zoom, window: null));
      await open(tester, desk, size: const Size(1200, 800));
      await begin(tester);
      desk.state('capturing', 3);
      await tester.pumpAndSettle();
      expect(desk.native.barSizes.toSet(), hasLength(1), reason: '$zoom%');
      final (width, height) = desk.native.barSizes.last;
      expect(width, 760 * zoom / 100);
      expect(height, inInclusiveRange(78 * zoom / 100, 79 * zoom / 100));
      await close(tester, desk);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('撮り方を、撮影の画面で変えられる。めくる向きは4つから選べる', (tester) async {
    final desk = Desk();
    desk.echo = true;
    await open(tester, desk, size: const Size(1200, 800));
    expect(find.text('撮り始められます'), findsNothing);
    final help = tester.getRect(find.textContaining('どの程度の変化で撮影するか'));
    expect(help.top, greaterThanOrEqualTo(tester.getRect(find.text('変化の検出感度')).bottom));
    expect(help.bottom, lessThanOrEqualTo(tester.getRect(find.widgetWithText(OutlinedButton, '標準')).top));
    await press(tester, '標準');
    await tester.tap(find.text('高（小さな変化も検出）').last);
    await tester.pumpAndSettle();
    expect((desk.sent('set_settings').last! as Json)['sensitivity'], 'high');
    expect(find.text('ページ送りの方向'), findsNothing);
    await press(tester, '自動ページ送り');
    var now = '右（→）';
    for (final (label, name) in [('上（↑）', 'up'), ('下（↓）', 'down'), ('左（←）', 'left'), ('右（→）', 'right')]) {
      await press(tester, now);
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
      expect((desk.sent('set_settings').last! as Json)['turn_direction'], name);
      now = label;
    }
    expect((desk.sent('set_settings').last! as Json)['sensitivity'], 'high', reason: '前の変更を消さない');
    await close(tester, desk);
  });

  testWidgets('初めは「自動で撮影」。手動にすると、使わない設定を隠し、撮影中も止めるボタンを出さない', (tester) async {
    final desk = Desk()..echo = true;
    await open(tester, desk, size: const Size(1200, 800));
    expect(tester.widget<SegmentedButton<bool>>(find.byType(SegmentedButton<bool>)).selected, {true});
    await press(tester, '自動ページ送り');
    await press(tester, '手動で撮影');
    expect((desk.sent('set_settings').last! as Json)['automatic'], isFalse);
    expect(find.textContaining('押したときだけ撮影します'), findsOneWidget);
    for (final gone in ['変化の検出感度', '自動ページ送り', '上限枚数']) {
      expect(find.text(gone), findsNothing, reason: gone);
    }
    await begin(tester);
    expect(desk.sent('start'), [
      {'turn_pages': false},
    ], reason: '前に選んだページ送りは、手動では使わない');
    desk.state('capturing', 2);
    await tester.pumpAndSettle();
    expect(find.text('手動撮影中　2枚'), findsOneWidget);
    expect(find.text('一時停止'), findsNothing);
    await press(tester, '今すぐ撮影');
    expect(desk.sent('snap'), hasLength(1));
    desk.state('paused', 2, reason: 'pc_locked');
    await tester.pumpAndSettle();
    expect(find.text('再開'), findsOneWidget);
    await close(tester, desk);
  });

  testWidgets('準備が終わるまで撮り方を出さず、終わったら、保存してある撮り方を出す', (tester) async {
    final desk = Desk(settings: {'sensitivity': 'low', 'max_pages': 250});
    await tester.pumpWidget(BinderApp(binder: desk.binder));
    expect(find.text('撮影設定'), findsNothing);
    await desk.client.launch();
    await tester.pumpAndSettle();
    expect(find.text('低（大きな変化のみ）'), findsOneWidget);
    await press(tester, '自動ページ送り');
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '250');
    await close(tester, desk);
  });

  testWidgets('上限は初めは「なし」で、1〜10000の半角数字だけを受け付ける', (tester) async {
    final desk = Desk();
    desk.echo = true;
    await open(tester, desk, size: const Size(1200, 800));
    await press(tester, '自動ページ送り');
    final field = find.byType(TextField);
    String text() => tester.widget<TextField>(field).controller!.text;
    Object? sent() => (desk.sent('set_settings').last! as Json)['max_pages'];
    expect(text(), '');
    expect(find.text('なし'), findsOneWidget);
    for (final (good, value) in [('1', 1), ('10000', 10000), ('250', 250)]) {
      await tester.enterText(field, good);
      await tester.pumpAndSettle();
      expect((text(), sent()), (good, value));
    }
    for (final bad in ['0', '10001', '99999', '-1', '1.5', '２５０', 'abc', '025']) {
      await tester.enterText(field, bad);
      await tester.pumpAndSettle();
      expect((text(), sent()), ('250', 250), reason: bad);
    }
    await tester.enterText(field, '');
    await tester.pumpAndSettle();
    expect(sent(), isNull);
    desk.echo = false;
    desk.answers['set_settings'] = failure('disk_full');
    await tester.enterText(field, '7');
    await tester.pumpAndSettle();
    expect(text(), '', reason: '保存できなければ、今の設定に戻す');
    expect(find.textContaining('空き容量の不足'), findsOneWidget);
    await close(tester, desk);
  });

  testWidgets('撮影中は、保存を終えた枚数を示す', (tester) async {
    final desk = await capturing(tester, Desk());
    desk.event('page_saved', {'page': 3, 'count': 2});
    await tester.pumpAndSettle();
    expect(find.text('撮影中　2枚'), findsOneWidget);
    await press(tester, '今すぐ撮影');
    expect(desk.sent('snap'), hasLength(1));
    await press(tester, '一時停止');
    desk.state('paused', 2, reason: 'user');
    await tester.pumpAndSettle();
    expect(find.text('一時停止中　2枚'), findsOneWidget);
    expect(find.text('閉じる'), findsNothing, reason: '自分で止めたときは、知らせを出さない');
    expect(find.text('再開'), findsOneWidget);
    expect(find.text('完了'), findsOneWidget);
    await close(tester, desk);
  });

  testWidgets('保存に失敗して止まったら、残っている枚数と次の操作を示す', (tester) async {
    final desk = await capturing(tester, Desk());
    desk.state('paused', 12, reason: 'disk_full', detail: {'saved': 12});
    await tester.pumpAndSettle();
    expect(find.textContaining('12枚目まで保存されています'), findsOneWidget);
    await tester.tap(find.widgetWithText(OutlinedButton, '再開'));
    await tester.pumpAndSettle();
    expect(desk.sent('resume'), hasLength(1));
    await close(tester, desk);
  });

  testWidgets('再開できるまで「撮影中」と示さない', (tester) async {
    final desk = await capturing(tester, Desk());
    desk.state('paused', 900, reason: 'user');
    await tester.pumpAndSettle();
    desk.answers['resume'] = null;
    await tester.tap(find.widgetWithText(OutlinedButton, '再開'));
    await tester.pumpAndSettle();
    expect(find.text('再開処理中です'), findsOneWidget);
    desk.state('capturing', 900);
    desk.engine.say({'v': 1, 'id': desk.engine.written.last['id'], ...ok});
    await tester.pumpAndSettle();
    expect(find.text('撮影中　900枚'), findsOneWidget);
    await close(tester, desk);
  });

  testWidgets('動き続ける知らせは、撮れるようになったら消える', (tester) async {
    final desk = await capturing(tester, Desk());
    desk.event('unsettled', {});
    await tester.pumpAndSettle();
    expect(find.textContaining('撮影範囲を指定し直して'), findsOneWidget);
    expect(find.text('閉じる'), findsOneWidget);
    expect(find.textContaining('外す'), findsNothing);
    desk.event('settled', {});
    await tester.pumpAndSettle();
    expect(find.textContaining('動きが続いている'), findsNothing);
    await close(tester, desk);
  });

  testWidgets('自動でめくるのは毎回オフから始まり、操作のたびに相手を手前に戻す', (tester) async {
    final desk = Desk();
    await open(tester, desk, size: const Size(1200, 800));
    await press(tester, '自動ページ送り');
    expect(desk.sent('focus_page'), isEmpty);
    await begin(tester);
    expect(desk.sent('start'), [
      {'turn_pages': true},
    ]);
    expect(desk.sent('focus_page'), hasLength(1), reason: '「撮影中」の知らせが、返事より遅れても戻す');
    desk.state('capturing', 0);
    await tester.pumpAndSettle();
    expect(find.text('撮影中（自動ページ送り）　0枚'), findsOneWidget);

    desk.native.calls.clear();
    await press(tester, '今すぐ撮影');
    expect(desk.sent('focus_page'), hasLength(2));
    expect(desk.native.calls, ['allow 42']);
    await tester.tapAt(tester.getBottomRight(find.byType(Scaffold)) - const Offset(5, 5)); // ボタンのないところ
    await tester.pumpAndSettle();
    expect(desk.sent('focus_page'), hasLength(3));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab); // キーで操作している間は、戻さない
    await tester.pumpAndSettle();
    expect(desk.sent('focus_page'), hasLength(3));

    desk.state('paused', 12, reason: 'last_page', detail: {'saved': 12});
    await tester.pumpAndSettle();
    expect(find.textContaining('ページ送り後も画面が変化しないため、撮影を停止しました。12枚目まで'), findsOneWidget);
    desk.answers['finish'] = success({'session': null, 'pages': <Object?>[], 'unreadable': 0});
    await tester.tap(find.widgetWithText(OutlinedButton, '完了'));
    await tester.pumpAndSettle();
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
    await close(tester, desk);
  });

  testWidgets('正しく撮れない状態で止まったら理由を示し、直っていなければ再開できない', (tester) async {
    final desk = await capturing(tester, Desk());
    desk.state('paused', 4, reason: 'screen_changed');
    await tester.pumpAndSettle();
    expect(find.textContaining('ディスプレイの構成が変更されたため'), findsOneWidget);
    desk.answers['resume'] = failure('screen_changed');
    await tester.tap(find.widgetWithText(OutlinedButton, '再開'));
    await tester.pumpAndSettle();
    expect(find.text('一時停止中　4枚'), findsOneWidget);
    expect(find.textContaining('ディスプレイの構成が変更されたため'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, '完了'), findsOneWidget, reason: '操作バーと同じボタンを、知らせに並べない');
    await close(tester, desk);
  });

  testWidgets('真っ黒な画面の知らせは、撮影を止めず、黒くなくなったら消える', (tester) async {
    final desk = await capturing(tester, Desk());
    desk.event('black_screen', {});
    await tester.pumpAndSettle();
    expect(find.textContaining('真っ黒な画面を検出しました'), findsOneWidget);
    expect(find.text('撮影中　0枚'), findsOneWidget);
    desk.event('settled', {});
    await tester.pumpAndSettle();
    expect(find.textContaining('真っ黒な画面を検出しました'), findsOneWidget);
    desk.event('black_screen_gone', {});
    await tester.pumpAndSettle();
    expect(find.textContaining('真っ黒な画面を検出しました'), findsNothing);
    await close(tester, desk);
  });

  testWidgets('知らせが出ても、ボタンの場所と、操作しているところは動かない', (tester) async {
    final desk = await capturing(tester, Desk());
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    final focused = FocusManager.instance.primaryFocus;
    final place = tester.getTopLeft(find.text('今すぐ撮影'));
    desk.event('error', {'error': 'hotkey_unavailable', 'detail': <String, Object?>{}});
    await tester.pumpAndSettle();
    expect(find.textContaining('Ctrl＋Alt＋F9'), findsOneWidget);
    expect(tester.getTopLeft(find.text('今すぐ撮影')), place);
    expect(FocusManager.instance.primaryFocus, same(focused));
    await close(tester, desk);
  });

  testWidgets('撮影中に落ちたら、同じ撮影を一時停止で開き直し、勝手に再開しない', (tester) async {
    final desk = Desk(engines: 2);
    await capturing(tester, desk);
    desk.event('page_saved', {'page': 5, 'count': 5});
    await tester.pumpAndSettle();
    desk.answers['reopen_capture'] = success({'session': '2026-12-25_100000', 'count': 5, 'unreadable': 0});
    desk.engine.crash();
    await tester.pump();
    await tester.pump();
    desk.state('paused', 5);
    await tester.pumpAndSettle();
    expect(desk.sent('reopen_capture'), [
      {'session': '2026-12-25_100000'},
    ]);
    expect(desk.sent('resume'), isEmpty);
    expect(find.textContaining('撮影処理が停止しました。5枚目まで保存されています'), findsOneWidget);
    await close(tester, desk);
  });

  testWidgets('前回が途中で終わっていたら知らせ、編集を再開できる', (tester) async {
    final desk = Desk(interrupted: {'session': '2026-12-25_100000', 'count': 3});
    desk.answers['open_session'] = success(pagesData(3));
    await open(tester, desk);
    expect(find.text('前回の撮影が正常に終了していません。編集を再開できます。'), findsOneWidget);
    await press(tester, '編集を再開');
    expect(desk.binder.screen.value, Screen.edit);
    expect(find.text('選択 3／3枚'), findsOneWidget);
    await close(tester, desk);
  });

  testWidgets('完了を押すと編集画面へ移る。1枚もなければ、理由を示して戻る', (tester) async {
    final desk = await capturing(tester, Desk());
    desk.answers['finish'] = success({'session': null, 'pages': <Object?>[], 'unreadable': 0});
    await press(tester, '完了');
    expect(find.textContaining('1枚も撮影されませんでした'), findsOneWidget);
    await begin(tester);
    desk.state('capturing', 0);
    desk.answers['finish'] = success(pagesData(2));
    await tester.pumpAndSettle();
    await press(tester, '完了');
    expect(desk.binder.screen.value, Screen.edit);
    expect(desk.native.calls.last, 'editor');
    await close(tester, desk);
  });

  testWidgets('撮影中に窓を閉じたら「完了」と同じ。待機中なら終わる', (tester) async {
    final desk = await capturing(tester, Desk());
    desk.answers['finish'] = success(pagesData(2));
    expect(await closeWindow(tester), AppExitResponse.cancel);
    expect(desk.binder.screen.value, Screen.edit);
    expect(await closeWindow(tester), AppExitResponse.exit);
    expect(desk.engine.killed, isTrue);
    await tester.pumpAndSettle();
  });

  testWidgets('撮影に写らない設定を付けられなければ、知らせる', (tester) async {
    final desk = Desk();
    desk.native.hidden = false;
    await capturing(tester, desk);
    expect(find.textContaining('写り込みます'), findsOneWidget);
    await close(tester, desk);
  });

  testWidgets('起動できなければ、理由と次の操作を示す', (tester) async {
    final desk = Desk(engines: 3);
    desk.answers['hello'] = failure('internal_error');
    await open(tester, desk);
    expect(desk.client.status, EngineStatus.unavailable);
    expect(find.textContaining('撮影機能を起動できません'), findsOneWidget);
    await close(tester, desk);
  });

  testWidgets('文字を2倍にしても、はみ出さずに読める。ボタンに名前があり、色の差も足りる', (tester) async {
    final handle = tester.ensureSemantics();
    final desk = Desk();
    await open(tester, desk, size: const Size(760, 900), text: 2);
    await begin(tester);
    desk.state('paused', 12, reason: 'disk_full', detail: {'saved': 12});
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(textContrastGuideline));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await close(tester, desk);
    handle.dispose();
  });
}
