import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screen_capture_binder/binder.dart';
import 'package:screen_capture_binder/widgets.dart';

import 'capture_test.dart' show close, go, open, press;
import 'fakes.dart';

Future<Desk> editing(
  WidgetTester tester, {
  int count = 6,
  Set<int> duplicates = const {},
  int unreadable = 0,
  int engines = 1,
  double text = 1,
}) async {
  final desk = Desk(interrupted: {'session': '2026-12-25_100000', 'count': count}, engines: engines);
  desk.answers['open_session'] = success(pagesData(count, duplicates: duplicates, unreadable: unreadable));
  await open(tester, desk, size: const Size(1200, 800), text: text);
  await press(tester, '編集を再開');
  return desk;
}

Map<String, Object?> lastArranged(Desk desk) => desk.sent('arrange').last! as Map<String, Object?>;

Future<void> key(WidgetTester tester, LogicalKeyboardKey key, {LogicalKeyboardKey? held}) async {
  if (held != null) {
    await tester.sendKeyDownEvent(held);
  }
  await tester.sendKeyEvent(key);
  if (held != null) {
    await tester.sendKeyUpEvent(held);
  }
  await tester.pumpAndSettle();
}

/// Tabだけで、目的のところまで進む。
Future<void> tabTo(WidgetTester tester, Finder target) async {
  for (var i = 0; i < 30; i++) {
    final focus = FocusManager.instance.primaryFocus;
    final here = focus is FocusScopeNode ? null : focus?.context;
    if (here != null &&
        focus!.debugLabel != '文字列' &&
        find.descendant(of: find.byWidget(here.widget), matching: target).evaluate().isNotEmpty) {
      return;
    }
    await key(tester, LogicalKeyboardKey.tab);
  }
  fail('Tabで届かない: $target');
}

void main() {
  testWidgets('重複は初めから外れ、理由も示す。枚数を常に示す', (tester) async {
    final desk = await editing(tester, duplicates: {2, 5});
    expect(find.text('選択 4／6枚'), findsOneWidget);
    expect(find.text('2　重複'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    await close(tester, desk);
  });

  testWidgets('キーボードだけで、選ぶ、並べ替える、元に戻すができる', (tester) async {
    final desk = await editing(tester);
    await key(tester, LogicalKeyboardKey.arrowRight);
    await key(tester, LogicalKeyboardKey.space);
    expect(lastArranged(desk), {
      'order': [1, 2, 3, 4, 5, 6],
      'selected': [1, 3, 4, 5, 6],
    });
    await key(tester, LogicalKeyboardKey.arrowRight, held: LogicalKeyboardKey.altLeft);
    expect(lastArranged(desk)['order'], [1, 3, 2, 4, 5, 6]);
    await key(tester, LogicalKeyboardKey.arrowRight, held: LogicalKeyboardKey.altLeft);
    expect(lastArranged(desk)['order'], [1, 3, 4, 2, 5, 6]);
    await key(tester, LogicalKeyboardKey.keyZ, held: LogicalKeyboardKey.controlLeft);
    expect(lastArranged(desk)['order'], [1, 3, 2, 4, 5, 6]);
    await press(tester, '元に戻す');
    expect(lastArranged(desk)['order'], [1, 2, 3, 4, 5, 6]);
    await press(tester, '元に戻す');
    expect(lastArranged(desk)['selected'], [1, 2, 3, 4, 5, 6]);
    expect(tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, '元に戻す')).enabled, isFalse);
    await close(tester, desk);
  });

  testWidgets('マウスで動かせる', (tester) async {
    final desk = await editing(tester);
    final from = tester.getCenter(find.text('1'));
    final to = tester.getCenter(find.text('3'));
    final gesture = await tester.startGesture(from);
    await gesture.moveTo(Offset.lerp(from, to, 0.5)!);
    await tester.pump();
    await gesture.moveTo(to);
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(lastArranged(desk)['order'], [2, 3, 1, 4, 5, 6]);
    await close(tester, desk);
  });

  testWidgets('返事を待つ間の変更は、最後の状態だけを送る', (tester) async {
    final desk = await editing(tester);
    desk.answers['arrange'] = null;
    await press(tester, 'すべて解除');
    await press(tester, 'すべて選択');
    await press(tester, 'すべて解除');
    expect(desk.sent('arrange'), hasLength(1));
    desk.answers['arrange'] = ok;
    desk.engine.say({'v': 1, 'id': desk.engine.written.last['id'], ...ok});
    await tester.pumpAndSettle();
    expect(desk.sent('arrange'), hasLength(2));
    expect(lastArranged(desk)['selected'], isEmpty);
    await close(tester, desk);
  });

  testWidgets('保存できなかったら、保存されている内容に戻して知らせる', (tester) async {
    final desk = await editing(tester);
    desk.answers['arrange'] = failure('disk_full');
    await press(tester, 'すべて解除');
    expect(find.text('選択 6／6枚'), findsOneWidget);
    expect(find.textContaining('変更前の状態に戻しました'), findsOneWidget);
    await close(tester, desk);
  });

  testWidgets('保存は1回の操作で終わり、進み具合と保存先を示す', (tester) async {
    final desk = await editing(tester);
    desk.answers['export'] = null;
    await tester.tap(find.text('PDFと画像を保存'));
    await tester.pump();
    desk.event('export_progress', {'done': 3, 'total': 6});
    await tester.pumpAndSettle();
    expect(find.text('保存中（3／6枚）'), findsOneWidget);
    expect(tester.widget<GoBack>(find.byType(GoBack)).onPressed, isNull, reason: '保存の途中は戻れない');
    desk.engine.say({
      'v': 1,
      'id': desk.engine.written.last['id'],
      ...success({'folder': r'D:\講義\2026', 'without_text': 0}),
    });
    await tester.pumpAndSettle();
    expect(find.textContaining(r'D:\講義\2026'), findsOneWidget);
    await press(tester, r'保存先：D:\講義\2026');
    expect(desk.native.calls.last, r'open D:\講義\2026');
    desk.native.opens = false;
    await press(tester, r'保存先：D:\講義\2026');
    expect(find.textContaining('フォルダを開けませんでした'), findsOneWidget);
    await close(tester, desk);
  });

  testWidgets('文字を読み取り終わるまで待ち、読み取れなかった枚数を知らせる', (tester) async {
    final desk = await editing(tester);
    desk.answers['export'] = null;
    await press(tester, 'PDFと画像を保存');
    final export = desk.engine.written.last['id'];
    desk.event('export_reading', {'done': 2, 'total': 6});
    await tester.pumpAndSettle();
    expect(find.text('文字認識を処理中（2／6枚）'), findsOneWidget);
    desk.event('export_progress', {'done': 1, 'total': 6});
    await tester.pumpAndSettle();
    expect(find.text('保存中（1／6枚）'), findsOneWidget);
    desk.engine.say({
      'v': 1,
      'id': export,
      ...success({'folder': r'D:\講義\2026', 'without_text': 4}),
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('うち4枚は文字を認識できなかったため'), findsOneWidget);
    await close(tester, desk);
  });

  testWidgets('保存先がなければ、選び直してそのまま保存する', (tester) async {
    final desk = await editing(tester);
    desk.answers['export'] = failure('export_folder_unavailable', {'folder': 'E:/抜いたUSB'});
    await press(tester, 'PDFと画像を保存');
    expect(find.textContaining('E:/抜いたUSB'), findsOneWidget);
    desk.native.folder = r'D:\講義';
    desk.answers['set_settings'] = success({...settingsData, 'export_folder': r'D:\講義'});
    desk.answers['export'] = success({'folder': r'D:\講義\2026', 'without_text': 0});
    await press(tester, '保存先を変更');
    expect((desk.sent('set_settings').last! as Json)['export_folder'], r'D:\講義');
    expect(find.textContaining('PDFと画像を保存しました（6枚）'), findsOneWidget);
    await close(tester, desk);
  });

  testWidgets('1枚も選んでいなければ保存できず、理由を示す', (tester) async {
    final desk = await editing(tester);
    await press(tester, 'すべて解除');
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'PDFと画像を保存')).onPressed, isNull);
    expect(find.text('保存する画像を1枚以上選択してください。'), findsOneWidget);
    await close(tester, desk);
  });

  testWidgets('大きく見たまま、前後、最初、最後に移れる。操作は画像の下に置き、選択の状態は出さない', (tester) async {
    final desk = await editing(tester);
    await key(tester, LogicalKeyboardKey.enter);
    expect(find.text('1／6'), findsOneWidget);
    for (final gone in ['入れる', '外す', '選択中', '未選択', '大きく', '小さく', '一覧に戻る']) {
      expect(find.textContaining(gone), findsNothing);
    }
    final picture = tester.getRect(find.byType(InteractiveViewer));
    for (final label in ['縮小', '標準', '拡大', '最初の画像', '前の画像', '次の画像', '最後の画像']) {
      expect(tester.getRect(find.byTooltip(label)).top, greaterThanOrEqualTo(picture.bottom), reason: label);
    }
    expect(tester.getRect(find.byTooltip('戻る')).bottom, lessThanOrEqualTo(picture.top));
    for (final (label, place) in [('最後の画像', '6／6'), ('前の画像', '5／6'), ('最初の画像', '1／6'), ('次の画像', '2／6')]) {
      await tester.tap(find.byTooltip(label));
      await tester.pumpAndSettle();
      expect(find.text(place), findsOneWidget, reason: label);
    }
    for (final (pressed, place) in [
      (LogicalKeyboardKey.end, '6／6'),
      (LogicalKeyboardKey.arrowRight, '6／6'),
      (LogicalKeyboardKey.home, '1／6'),
      (LogicalKeyboardKey.arrowRight, '2／6'),
    ]) {
      await key(tester, pressed);
      expect(find.text(place), findsOneWidget);
    }
    await tester.tap(find.byTooltip('戻る'));
    await tester.pumpAndSettle();
    await key(tester, LogicalKeyboardKey.space);
    expect(lastArranged(desk)['selected'], [1, 3, 4, 5, 6], reason: '戻った後も、見ていた1枚を操作できる');
    await close(tester, desk);
  });

  testWidgets('虫眼鏡とCtrl＋ホイールで、拡大、縮小、標準に切り替える。ホイールだけでは変えない', (tester) async {
    final desk = await editing(tester);
    await key(tester, LogicalKeyboardKey.enter);
    final viewer = find.byType(InteractiveViewer);
    Matrix4 view() => tester.widget<InteractiveViewer>(viewer).transformationController!.value;
    double scale() => view().entry(0, 0);
    Future<void> press(String label) async {
      await tester.tap(find.byTooltip(label));
      await tester.pumpAndSettle();
    }

    await press('拡大');
    expect(scale(), 1.5);
    await press('縮小');
    await press('縮小');
    expect(scale(), 0.75);
    await press('標準');
    expect(view(), Matrix4.identity());

    final mouse = TestPointer(1, PointerDeviceKind.mouse);
    final at = tester.getTopLeft(viewer) + const Offset(100, 80);
    mouse.hover(at);
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, -100)));
    await tester.pumpAndSettle();
    expect(scale(), 1);
    final controller = tester.widget<InteractiveViewer>(viewer).transformationController!;
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    for (final expected in [1.5, 2.0]) {
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, -100)));
      await tester.pumpAndSettle();
      expect(scale(), expected);
      final under = controller.toScene(const Offset(100, 80));
      expect((under - const Offset(100, 80)).distance, lessThan(0.01), reason: 'カーソルの下は動かない');
    }
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, 100)));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(scale(), 1.5);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit0, character: '0');
    await tester.pumpAndSettle();
    expect(scale(), 1);
    await close(tester, desk);
  });

  testWidgets('編集中に落ちたら開き直し、最後の状態を送り直す', (tester) async {
    final desk = await editing(tester, engines: 2);
    desk.answers['arrange'] = null;
    await press(tester, 'すべて解除');
    desk.answers['arrange'] = ok;
    desk.engine.crash();
    await tester.pumpAndSettle();
    expect(desk.sent('open_session'), hasLength(2));
    expect(desk.sent('arrange'), hasLength(2));
    expect(lastArranged(desk)['selected'], isEmpty);
    expect(find.text('選択 0／6枚'), findsOneWidget);
    await close(tester, desk);
  });

  testWidgets('読めない画像があれば枚数を示す。左上の「戻る」で、開く前の画面に戻る', (tester) async {
    final desk = await editing(tester, unreadable: 2);
    expect(find.textContaining('2枚の画像が破損している'), findsOneWidget);
    expect(find.text('閉じる'), findsNothing);
    await tester.tap(find.byTooltip('戻る'));
    await tester.pumpAndSettle();
    expect(desk.sent('close_session'), hasLength(1));
    expect(desk.binder.screen.value, Screen.capture);
    await close(tester, desk);
  });

  testWidgets('設定で、保存先を変えられる。撮り方は、撮影の画面だけに置く', (tester) async {
    final desk = Desk()..echo = true;
    desk.native.folder = r'D:\講義';
    await open(tester, desk, size: const Size(1200, 800));
    await go(tester, '設定');
    expect(find.text(r'C:\home\正式版'), findsOneWidget);
    expect(find.text('変化の検出感度'), findsNothing);
    await press(tester, '保存先を変更');
    expect(find.text(r'D:\講義'), findsOneWidget);
    await press(tester, '既定の保存先に戻す');
    expect((desk.sent('set_settings').last! as Json)['export_folder'], isNull);
    await close(tester, desk);
  });

  testWidgets('文字を2倍にしても、はみ出さない。ボタンに名前があり、色の差も足りる', (tester) async {
    final handle = tester.ensureSemantics();
    final desk = await editing(tester, duplicates: {2}, text: 2);
    expect(tester.takeException(), isNull);
    expect(find.bySemanticsLabel('2枚目、未選択、重複'), findsOneWidget);
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(textContrastGuideline));
    await key(tester, LogicalKeyboardKey.enter);
    expect(tester.takeException(), isNull);
    await close(tester, desk);
    handle.dispose();
  });

  testWidgets('撮影、設定、撮影履歴、閲覧も、文字を2倍にしてはみ出さない。名前があり、色の差も足りる', (tester) async {
    final handle = tester.ensureSemantics();
    final desk = Desk();
    libraryAnswers(desk);
    await open(tester, desk, size: const Size(1200, 800), text: 2);
    for (final screen in ['撮影', '注意事項', 'マニュアル', '設定', '撮影履歴', '閲覧']) {
      await go(tester, screen);
      expect(tester.takeException(), isNull, reason: screen);
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await expectLater(tester, meetsGuideline(textContrastGuideline));
    }
    await press(tester, '画像');
    expect(tester.takeException(), isNull);
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(textContrastGuideline));
    await press(tester, '2026-12-25 10:00:00（2）　3枚');
    expect(tester.takeException(), isNull);
    await key(tester, LogicalKeyboardKey.enter);
    expect(tester.takeException(), isNull);
    await close(tester, desk);
    handle.dispose();
  });

  testWidgets('キーだけで、撮り方を変え、撮り始められる', (tester) async {
    final desk = Desk()..echo = true;
    await open(tester, desk, size: const Size(1200, 800));
    while (FocusManager.instance.primaryFocus!.context!.findAncestorWidgetOfExactType<Checkbox>() == null) {
      await key(tester, LogicalKeyboardKey.tab);
    }
    await key(tester, LogicalKeyboardKey.space);
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);
    await tabTo(tester, find.text('右（→）'));
    await key(tester, LogicalKeyboardKey.enter);
    await key(tester, LogicalKeyboardKey.arrowDown);
    await key(tester, LogicalKeyboardKey.enter);
    expect((desk.sent('set_settings').last! as Json)['turn_direction'], 'left');
    await tabTo(tester, find.text('START'));
    await key(tester, LogicalKeyboardKey.enter);
    await tabTo(tester, find.text('START'));
    await key(tester, LogicalKeyboardKey.enter);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(desk.sent('start'), [
      {'turn_pages': true},
    ]);
    await close(tester, desk);
  });
}
