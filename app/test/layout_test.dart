import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'capture_test.dart' show close, go, open, press;
import 'fakes.dart';
import 'search_test.dart' show field;

// 部品の高さは、最初に作った見た目の設定で決まる。このファイルは、すべてWindowsとして動かす
final _windows = TargetPlatformVariant.only(TargetPlatform.windows);

void main() {
  testWidgets('閲覧も撮影履歴も、検索の欄とボタンを同じ1行に、高さをそろえて並べる', (tester) async {
    final desk = Desk();
    libraryAnswers(desk);
    await open(tester, desk, size: const Size(1200, 800));
    final places = <List<Rect>>[];
    for (final screen in ['閲覧', '撮影履歴']) {
      await go(tester, screen);
      final boxes = [
        for (final label in ['開始日', '終了日', '画像中のキーワード']) tester.getRect(field(label)),
        tester.getRect(find.widgetWithText(FilledButton, '検索')),
        tester.getRect(find.widgetWithText(OutlinedButton, '条件をクリア')),
      ];
      expect({for (final box in boxes) (box.top, box.height)}, hasLength(1));
      for (final (index, box) in boxes.skip(1).indexed) {
        expect(box.left, greaterThan(boxes[index].right));
      }
      places.add(boxes);
    }
    expect(places.first, places.last);
    await close(tester, desk);
  }, variant: _windows);

  testWidgets('ページ送りの方向と上限枚数は、見出しと欄の上端、欄の高さがそろう', (tester) async {
    final desk = Desk();
    await open(tester, desk, size: const Size(1200, 800));
    await press(tester, '自動ページ送り');
    expect(tester.getTopLeft(find.text('ページ送りの方向')).dy, tester.getTopLeft(find.text('上限枚数')).dy);
    final choice = tester.getRect(find.widgetWithText(OutlinedButton, '右（→）'));
    final field = tester.getRect(find.byType(TextField));
    final help = tester.getRect(find.textContaining('空欄の場合は上限なし'));
    expect((field.top, help.top), (choice.top, choice.bottom), reason: '説明は、欄のすぐ下から始まる');
    await close(tester, desk);
  }, variant: _windows);
}
