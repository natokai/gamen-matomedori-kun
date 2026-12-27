import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'capture_test.dart' show capturing, close, go, open, press;
import 'edit_test.dart' show editing, key;
import 'fakes.dart';

/// 最後にコピーした文字列。
String copied(WidgetTester tester) => _clipboard;
String _clipboard = '';

void watchClipboard(WidgetTester tester) {
  _clipboard = '';
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      _clipboard = (call.arguments as Map<Object?, Object?>)['text']! as String;
    }
    return null;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
}

/// マウスで、文字の左端から右端までなぞる。
Future<void> drag(WidgetTester tester, Finder text) async {
  final box = tester.getRect(text);
  final gesture = await tester.startGesture(box.centerLeft + const Offset(1, 0), kind: PointerDeviceKind.mouse);
  await tester.pump();
  await gesture.moveTo(box.centerRight - const Offset(1, 0));
  await tester.pump();
  await gesture.up();
  await tester.pumpAndSettle();
}

/// Tabで移り、[area] 番目の文字列のまとまりを、全部選んでコピーする。
Future<void> copyAllByKey(WidgetTester tester, {int area = 1}) async {
  var found = 0;
  for (var i = 0; i < 40; i++) {
    if (FocusManager.instance.primaryFocus?.debugLabel == '文字列' && ++found == area) {
      await key(tester, LogicalKeyboardKey.keyA, held: LogicalKeyboardKey.controlLeft);
      await key(tester, LogicalKeyboardKey.keyC, held: LogicalKeyboardKey.controlLeft);
      return;
    }
    await key(tester, LogicalKeyboardKey.tab);
  }
  fail('Tabで文字列に届かない');
}

void main() {
  testWidgets('保存先を、マウスでなぞってコピーできる', (tester) async {
    watchClipboard(tester);
    final desk = Desk();
    await open(tester, desk, size: const Size(1200, 800));
    await go(tester, '設定');
    await drag(tester, find.text(r'C:\home\正式版'));
    await key(tester, LogicalKeyboardKey.keyC, held: LogicalKeyboardKey.controlLeft);
    expect(copied(tester), r'C:\home\正式版');
    await close(tester, desk);
  });

  testWidgets('どの画面の文字列も、キーだけでコピーできる。ボタンの名前は混ざらない', (tester) async {
    watchClipboard(tester);
    final desk = Desk();
    libraryAnswers(desk);
    await open(tester, desk, size: const Size(1200, 800));
    for (final (screen, text, area) in [
      ('設定', r'C:\home\正式版', 1),
      ('閲覧', '2件', 1),
      ('閲覧', r'保存先：C:\home\正式版', 2),
      ('撮影履歴', '2026-12-25 10:00:00', 2),
      ('注意事項', '撮影範囲に映ったものは', 1),
      ('マニュアル', '操作バーは撮影画像に写りません', 1),
      ('撮影', '撮影範囲を指定し', 1),
    ]) {
      await go(tester, screen);
      if (screen == 'マニュアル') {
        await press(tester, '基本の使い方');
      }
      await copyAllByKey(tester, area: area);
      expect(copied(tester), contains(text), reason: screen);
      if (screen != 'マニュアル') {
        // 説明の文に、ボタンの名前が出てくる
        for (final button in ['保存先を変更', 'PDFを開く', '削除', '検索']) {
          expect(copied(tester), isNot(contains(button)), reason: screen);
        }
      }
    }
    await close(tester, desk);
  });

  testWidgets('操作バーと編集画面の知らせをコピーできる', (tester) async {
    watchClipboard(tester);
    final desk = await capturing(tester, Desk());
    desk.state('paused', 12, reason: 'disk_full', detail: {'saved': 12});
    await tester.pumpAndSettle();
    await copyAllByKey(tester);
    expect(copied(tester), contains('12枚目まで保存されています'));
    desk.answers['finish'] = success(pagesData(3, unreadable: 2));
    await tester.tap(find.widgetWithText(OutlinedButton, '完了'));
    await tester.pumpAndSettle();
    await drag(tester, find.textContaining('2枚の画像が破損している'));
    await key(tester, LogicalKeyboardKey.keyC, held: LogicalKeyboardKey.controlLeft);
    expect(copied(tester), isNotEmpty);
    expect('2枚の画像が破損しているため、読み込めませんでした。その他の画像は編集できます。', contains(copied(tester)));
    await close(tester, desk);
  });

  testWidgets('右クリックの操作も日本語で出る', (tester) async {
    watchClipboard(tester);
    final desk = Desk();
    await open(tester, desk, size: const Size(1200, 800));
    await go(tester, '設定');
    await tester.tapAt(tester.getCenter(find.text(r'C:\home\正式版')), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await press(tester, 'すべて選択');
    await tester.tapAt(tester.getCenter(find.text(r'C:\home\正式版')), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await press(tester, 'コピー');
    expect(copied(tester), isNotEmpty);
    await close(tester, desk);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('編集の一覧では、Ctrl＋Aは今までどおり画像を選ぶ', (tester) async {
    watchClipboard(tester);
    final desk = await editing(tester);
    await press(tester, 'すべて解除');
    await tester.tap(find.text('1'));
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    await key(tester, LogicalKeyboardKey.keyA, held: LogicalKeyboardKey.controlLeft);
    expect(find.text('選択 6／6枚'), findsOneWidget);
    await close(tester, desk);
  });
}
