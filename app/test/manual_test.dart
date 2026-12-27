import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screen_capture_binder/manual/manual_text.dart';

import 'capture_test.dart' show close, go, open;
import 'edit_test.dart' show key;
import 'fakes.dart';
import 'trail_test.dart' show back, forward;

void main() {
  testWidgets('マニュアルは、目次から章を開き、「←」で目次に戻る。どの幅でも、全部の章を読める', (tester) async {
    for (final width in [1200.0, 640.0]) {
      final desk = Desk();
      await open(tester, desk, size: Size(width, 800));
      await go(tester, 'マニュアル');
      for (final chapter in manual) {
        await tester.ensureVisible(find.text(chapter.title));
        await tester.tap(find.text(chapter.title));
        await tester.pumpAndSettle();
        expect(find.text(chapter.summary), findsNothing, reason: '目次と入れ替わる');
        for (final part in chapter.parts) {
          for (final text in [...part.steps, for (final (_, text) in part.items) text]) {
            expect(find.text(text), findsWidgets, reason: chapter.title);
          }
        }
        await tester.tap(find.byTooltip('戻る'));
        await tester.pumpAndSettle();
        expect(find.text(chapter.summary), findsOneWidget);
      }
      await close(tester, desk);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('Escとマウスの「戻る」でも目次に戻り、「進む」で同じ章を開く', (tester) async {
    final desk = Desk();
    await open(tester, desk, size: const Size(1200, 800));
    await go(tester, 'マニュアル');
    final summary = find.text(manual[1].summary);
    await tester.tap(summary);
    await tester.pumpAndSettle();
    await key(tester, LogicalKeyboardKey.escape);
    expect(summary, findsOneWidget);
    await key(tester, LogicalKeyboardKey.enter);
    expect(summary, findsNothing, reason: '見ていた章から、キーで続けられる');
    await back(tester);
    expect(summary, findsOneWidget);
    await back(tester);
    expect(summary, findsOneWidget, reason: '目次より前には戻らない');
    await forward(tester);
    expect(summary, findsNothing);
    expect(find.text(manual[1].title), findsOneWidget);
    await close(tester, desk);
  });

  testWidgets('注意事項は、サイドバーの下のほうで、外観のすぐ上に区切って出す', (tester) async {
    final desk = Desk();
    await open(tester, desk, size: const Size(1200, 800));
    final entry = tester.getRect(find.widgetWithText(TextButton, '注意事項'));
    final above = tester.getRect(find.widgetWithText(TextButton, 'マニュアル'));
    final below = tester.getRect(find.widgetWithText(TextButton, '外観：システム'));
    expect(entry.top - above.bottom, greaterThan(200));
    expect(below.top - entry.bottom, inInclusiveRange(0, 40));
    await go(tester, '注意事項');
    expect(find.textContaining('撮影範囲に映ったものは'), findsOneWidget);
    await close(tester, desk);
  });
}
