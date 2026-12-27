import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'capture_test.dart' show capturing, close, go, open;
import 'edit_test.dart' show editing, key;
import 'fakes.dart';

/// [work] の間に作り直した部品の数。
Future<Map<String, int>> rebuilt(Future<void> Function() work) async {
  final counts = <String, int>{};
  debugOnRebuildDirtyWidget = (element, _) {
    final name = '${element.widget.runtimeType}';
    counts[name] = (counts[name] ?? 0) + 1;
  };
  try {
    await work();
  } finally {
    debugOnRebuildDirtyWidget = null;
  }
  return counts;
}

int _of(Map<String, int> counts, String name) => counts[name] ?? 0;

/// 関係のない部品を作り直していないことを、作り直した数で確かめる（NFR-0003）。
void main() {
  testWidgets('編集で1枚を操作しても、その1枚と枚数のほかは作り直さない', (tester) async {
    final desk = await editing(tester);
    final toggled = await rebuilt(() => key(tester, LogicalKeyboardKey.space));
    expect(_of(toggled, '_PageTile'), 1);
    expect([
      for (final name in ['Sidebar', 'EditView', '_Toolbar', 'PictureGrid']) _of(toggled, name),
    ], everyElement(0));
    final moved = await rebuilt(() => key(tester, LogicalKeyboardKey.arrowRight));
    expect(_of(moved, '_PageTile'), 2, reason: '前の1枚と、次の1枚');
    expect([
      for (final name in ['OutlinedButton', 'EditView', 'PictureGrid']) _of(moved, name),
    ], everyElement(0));
    await close(tester, desk);
  });

  testWidgets('裏で文字の読み取りが進んでも、どの画面も作り直さない', (tester) async {
    final desk = Desk();
    libraryAnswers(desk);
    await open(tester, desk, size: const Size(1200, 800));
    for (final screen in ['撮影', '閲覧', '撮影履歴', '設定']) {
      await go(tester, screen);
      desk.event('reading', {'left': 9, 'unreadable': 0});
      final counts = await rebuilt(() async {
        desk.event('reading', {'left': 8, 'unreadable': 0});
        await tester.pumpAndSettle();
      });
      expect(counts, isEmpty, reason: screen);
    }
    await close(tester, desk);
  });

  testWidgets('一度開いた画面に戻っても、中身を作り直さない', (tester) async {
    final desk = Desk();
    libraryAnswers(desk);
    await open(tester, desk, size: const Size(1200, 800));
    await go(tester, '閲覧');
    await go(tester, '設定');
    final counts = await rebuilt(() => go(tester, '閲覧'));
    expect([
      for (final name in ['LibraryView', 'SettingsView']) _of(counts, name),
    ], everyElement(0));
    for (final name in ['PictureTile', 'Image']) {
      expect(_of(counts, name), lessThanOrEqualTo(1), reason: '操作していた1枚だけは、印を付け直す');
    }
    expect(_of(counts, '_SideRow'), 2, reason: '選んだ行と、選んでいた行だけ');
    await close(tester, desk);
  });

  testWidgets('1枚撮るごとに作り直すのは、枚数と最後の1枚だけ', (tester) async {
    final desk = await capturing(tester, Desk());
    final counts = await rebuilt(() async {
      desk.event('page_saved', {'page': 1, 'count': 1});
      await tester.pumpAndSettle();
    });
    expect([
      for (final name in ['CaptureBar', 'FilledButton', 'OutlinedButton', 'NoticeBox']) _of(counts, name),
    ], everyElement(0));
    await close(tester, desk);
  });
}
