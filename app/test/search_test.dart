import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'capture_test.dart' show close, go, open, press;
import 'copy_test.dart' show copied, drag, watchClipboard;
import 'edit_test.dart' show editing, key, tabTo;
import 'fakes.dart';
import 'history_test.dart' show rows;
import 'library_test.dart' show reading, shown;

Finder field(String label) => find.widgetWithText(TextField, label);

/// 入力が止まってから、検索が始まるまで待つ。
Future<void> pause(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pumpAndSettle();
}

Future<void> searchFor(WidgetTester tester, String words) async {
  await tester.enterText(field('画像中のキーワード'), words);
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('検索した後で保存先が使えなくなっても、検索し直す間、前の結果を出しておく', (tester) async {
    final desk = await reading(tester);
    await searchFor(tester, '認証');
    await go(tester, '設定');
    desk.answers['list_saved'] = failure('export_folder_unavailable', {'folder': r'E:\講義'});
    desk.answers['search'] = null; // 返事を待っている間
    await go(tester, '閲覧');
    expect(tester.takeException(), isNull);
    expect(find.text('2件'), findsOneWidget);
    await close(tester, desk);
  });

  testWidgets('キーワードで検索し、キーだけで開ける。どこにある画像かと、見つかった行を示す', (tester) async {
    final desk = await reading(tester);
    await searchFor(tester, '認証');
    expect(desk.sent('search'), [
      {'query': '認証', 'first': null, 'last': null},
    ]);
    expect(find.text('2件'), findsOneWidget);
    expect(find.text('2026-12-25 10:00:00（2）　2枚目\n認証と認可は、似た言葉です／認証の基礎'), findsOneWidget);
    expect(find.text('2026-12-24 09:00:00　1枚目\n認証コード'), findsOneWidget);
    expect(shown(tester), {r'C:\home\正式版\2026-12-25_100000_2\画像\002.png', r'C:\home\正式版\2026-12-24_090000\画像\001.png'});
    await tabTo(tester, find.byType(GridView));
    await key(tester, LogicalKeyboardKey.arrowRight);
    await key(tester, LogicalKeyboardKey.enter);
    expect(find.text('2／2'), findsOneWidget);
    await key(tester, LogicalKeyboardKey.arrowLeft);
    expect(desk.sent('read_text').last, {'place': 'saved', 'folder': '2026-12-25_100000_2', 'image': '002.png'});
    await press(tester, r'保存先：C:\home\正式版\2026-12-25_100000_2');
    expect(desk.native.calls.last, r'open C:\home\正式版\2026-12-25_100000_2');
    await go(tester, '設定');
    await go(tester, '閲覧');
    expect(find.text('1／2'), findsOneWidget, reason: '見ていた画像に戻る');
    expect(desk.sent('search'), hasLength(2), reason: 'ほかの画面の間に変わったかもしれないので、検索し直す');
    await key(tester, LogicalKeyboardKey.escape);
    await key(tester, LogicalKeyboardKey.enter);
    expect(find.text('1／2'), findsOneWidget, reason: '戻った後も、見ていた1枚を操作できる');
    await key(tester, LogicalKeyboardKey.escape);
    await press(tester, '条件をクリア');
    expect(find.text(r'保存先：C:\home\正式版'), findsOneWidget);
    await close(tester, desk);
  });

  testWidgets('見つからないことと、まだ読んでいないことを区別して示す', (tester) async {
    final desk = await reading(tester);
    desk.answers['search'] = hitsData([], left: 12);
    desk.event('reading', {'left': 12, 'unreadable': 0});
    await searchFor(tester, '認可');
    expect(find.text('0件'), findsOneWidget);
    expect(find.text('文字認識の処理待ちが12枚あります。'), findsOneWidget);
    desk.event('reading', {'left': 0, 'unreadable': 1});
    await tester.pumpAndSettle();
    expect(find.textContaining('破損により認識できない画像が1枚あります。'), findsOneWidget);
    expect(find.textContaining('文字認識は完了'), findsNothing, reason: '読み終えたことは、わざわざ示さない');
    expect(find.textContaining('再度検索すると'), findsOneWidget);
    desk.event('error', {'error': 'text_reading_failed', 'detail': <String, Object?>{}});
    await tester.pumpAndSettle();
    expect(find.textContaining('検索対象にならない画像があります'), findsOneWidget);
    await close(tester, desk);
  });

  testWidgets('空白だけのキーワードは使わない。使えない保存先と失敗を、黙って見過ごさない', (tester) async {
    final desk = await reading(tester);
    await searchFor(tester, '　');
    expect(desk.sent('search'), isEmpty);
    expect(find.text(r'保存先：C:\home\正式版'), findsOneWidget);
    desk.answers['search'] = failure('export_folder_unavailable', {'folder': 'E:/抜いたUSB'});
    await searchFor(tester, '認証');
    expect(find.textContaining('E:/抜いたUSB'), findsOneWidget);
    expect(find.text('設定を開く'), findsOneWidget);
    desk.answers['search'] = failure('internal_error');
    await searchFor(tester, '秘密の言葉');
    expect(find.textContaining('予期しないエラー'), findsOneWidget);
    expect(desk.records.join(), isNot(contains('秘密')));
    await close(tester, desk);
  });

  testWidgets('閲覧も撮影履歴も、開始日、終了日、キーワードをまとめて絞り込む', (tester) async {
    final desk = Desk();
    libraryAnswers(desk);
    await open(tester, desk, size: const Size(1200, 800));
    await go(tester, '撮影履歴');
    await tester.enterText(field('開始日'), '２０２６／１２／１');
    await tester.enterText(field('終了日'), '20261225');
    await searchFor(tester, ' 認証 ');
    expect(desk.sent('list_sessions').last, {'query': '認証', 'first': '2026-12-01', 'last': '2026-12-25'});
    expect(find.text('2026-12-01'), findsOneWidget, reason: '決まった形に直して見せる');
    await go(tester, '閲覧');
    await go(tester, '撮影履歴');
    expect(find.text('2026-12-01'), findsOneWidget, reason: '画面を移っても覚えている');
    expect(desk.sent('list_sessions').last, {'query': '認証', 'first': '2026-12-01', 'last': '2026-12-25'});
    await press(tester, '条件をクリア');
    expect(find.text('2026-12-01'), findsNothing);
    expect(desk.sent('list_sessions').last, {'query': null, 'first': null, 'last': null});

    await go(tester, '閲覧');
    await tester.enterText(field('開始日'), '2026-12-25');
    desk.answers['list_saved'] = savedData([], total: 2);
    await press(tester, '検索');
    expect(desk.sent('list_saved').last, {'query': null, 'first': '2026-12-25', 'last': null});
    expect(find.text('0件／全2件'), findsOneWidget);
    expect(find.text('条件に一致する保存データはありません。'), findsOneWidget);
    await close(tester, desk);
  });

  testWidgets('入力が止まると、1回だけ検索する。変換中と、条件が変わらないときは検索しない', (tester) async {
    final desk = Desk();
    libraryAnswers(desk);
    await open(tester, desk, size: const Size(1200, 800));
    await go(tester, '撮影履歴');
    final words = field('画像中のキーワード');
    int count() => desk.sent('list_sessions').length;
    final before = count();
    for (final typed in ['認', '認証', '認証の']) {
      await tester.enterText(words, typed);
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(count(), before, reason: '入力が続いている間は待つ');
    await pause(tester);
    expect(count(), before + 1);
    expect(desk.sent('list_sessions').last, {'query': '認証の', 'first': null, 'last': null});

    Future<void> type(String text, {required bool converting}) async {
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
          composing: converting ? TextRange(start: 0, end: text.length) : TextRange.empty,
        ),
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
    }

    await type('きそ', converting: true);
    await type('基礎', converting: true);
    expect(count(), before + 1, reason: '変換が終わるまで待つ');
    await type('基礎', converting: false);
    expect(count(), before + 2);
    expect((desk.sent('list_sessions').last! as Json)['query'], '基礎');
    await type('基礎 ', converting: false);
    expect(count(), before + 2, reason: '条件は変わっていない');
    await tester.enterText(field('終了日'), '20261225');
    await pause(tester);
    expect(desk.sent('list_sessions').last, {'query': '基礎', 'first': null, 'last': '2026-12-25'});
    await close(tester, desk);
  });

  testWidgets('検索の返事を待つ間に条件が変わったら、途中のものは飛ばし、最後の条件だけを検索する', (tester) async {
    final desk = Desk();
    libraryAnswers(desk);
    await open(tester, desk, size: const Size(1200, 800));
    await go(tester, '撮影履歴');
    final answer = desk.answers['list_sessions'];
    final before = desk.sent('list_sessions').length;
    desk.answers['list_sessions'] = null;
    for (final words in ['認証', '基礎', '利用者']) {
      await searchFor(tester, words);
    }
    expect(desk.sent('list_sessions'), hasLength(before + 1), reason: '同時に2つは検索しない');
    desk.answers['list_sessions'] = answer;
    desk.engine.say({'v': 1, 'id': desk.engine.written.last['id'], ...answer!});
    await tester.pumpAndSettle();
    expect([for (final sent in desk.sent('list_sessions').skip(before)) (sent! as Json)['query']], ['認証', '利用者']);
    await close(tester, desk);
  });

  testWidgets('Enterですぐに検索するのはキーワードの欄だけ。続けて押しても、画像を開かない', (tester) async {
    final desk = await reading(tester);
    final before = desk.sent('list_saved').length;
    await tester.enterText(field('開始日'), '2026/12/1');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(desk.sent('list_saved'), hasLength(before));
    expect(find.text('2026-12-01'), findsOneWidget);
    await tester.enterText(field('画像中のキーワード'), '認証');
    for (var i = 0; i < 2; i++) {
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await key(tester, LogicalKeyboardKey.enter);
    }
    expect(desk.sent('search'), hasLength(2));
    await pause(tester);
    expect(desk.sent('search'), hasLength(2), reason: '入力が止まったときに、もう一度は検索しない');
    expect(find.text('2件'), findsOneWidget);
    await press(tester, '検索');
    await key(tester, LogicalKeyboardKey.enter);
    expect(find.text('2件'), findsOneWidget, reason: '「検索」を押した後も、一覧のまま');
    await close(tester, desk);
  });

  testWidgets('一覧では当てはまる書き出しを、画像では当てはまる画像を出し、どちらも中へは移らない', (tester) async {
    final desk = await reading(tester, pictures: false);
    desk.answers['list_saved'] = savedData([
      {'name': '2026-12-24_090000', 'count': 1, 'cover': '001.png', 'pdf': false},
    ], total: 2);
    await tester.enterText(field('画像中のキーワード'), '認証');
    await pause(tester);
    expect(desk.sent('list_saved').last, {'query': '認証', 'first': null, 'last': null});
    expect(desk.sent('search'), isEmpty);
    expect(rows(tester), ['12-24 09']);
    expect(find.text('1件／全2件'), findsOneWidget);
    await press(tester, '画像');
    expect(desk.sent('search').last, {'query': '認証', 'first': null, 'last': null});
    expect(shown(tester), hasLength(2));
    expect(field('画像中のキーワード'), findsOneWidget);
    await press(tester, '一覧');
    expect(rows(tester), ['12-24 09']);
    expect(desk.sent('open_saved'), isEmpty);
    expect(desk.sent('read_text'), isEmpty);
    await press(tester, '画像を表示');
    expect(find.byType(TextField), findsNothing);
    await key(tester, LogicalKeyboardKey.escape);
    expect(find.text('認証'), findsOneWidget, reason: '戻ると、条件も一覧も前のまま');
    expect(rows(tester), ['12-24 09']);
    await close(tester, desk);
  });

  testWidgets('日付の入力の途中では理由を示さず、欄を離れたら示す。直すと消えて検索する', (tester) async {
    final desk = await reading(tester);
    final before = desk.sent('list_saved').length;
    final reason = find.textContaining('実在する日付を入力してください');
    await tester.enterText(field('開始日'), '2026-12');
    await pause(tester);
    expect(reason, findsNothing);
    await tester.tap(field('画像中のキーワード'));
    await tester.pumpAndSettle();
    expect(reason, findsOneWidget);
    expect(desk.sent('list_saved'), hasLength(before));
    await tester.enterText(field('開始日'), '2026-12-2');
    await pause(tester);
    expect(reason, findsNothing);
    expect(desk.sent('list_saved').last, {'query': null, 'first': '2026-12-02', 'last': null});
    expect(find.text('2026-12-2'), findsOneWidget, reason: '続きを打てるよう、入力の途中では直さない');
    await close(tester, desk);
  });

  testWidgets('実在しない日付と、開始日より前の終了日では検索せず、直すところを示す', (tester) async {
    final desk = await reading(tester);
    final before = desk.sent('list_saved').length;
    for (final wrong in ['2026-02-30', 'きのう', '2026-13-01']) {
      await tester.enterText(field('開始日'), wrong);
      await press(tester, '検索');
      expect(find.textContaining('実在する日付を入力してください'), findsOneWidget, reason: wrong);
    }
    await tester.enterText(field('開始日'), '2026-12-25');
    await tester.enterText(field('終了日'), '2026-12-24');
    await press(tester, '検索');
    expect(find.text('開始日以降の日付を入力してください。'), findsOneWidget);
    expect(desk.sent('list_saved'), hasLength(before));
    await tester.enterText(field('終了日'), '2026-12-25');
    await press(tester, '検索');
    expect(find.text('開始日以降の日付を入力してください。'), findsNothing);
    expect(desk.sent('list_saved').last, {'query': null, 'first': '2026-12-25', 'last': '2026-12-25'});
    await close(tester, desk);
  });

  testWidgets('日付を日本語のカレンダーで選べる。年を替えただけでは閉じず、やめると変えない', (tester) async {
    final desk = await reading(tester);
    await tester.enterText(field('終了日'), '2026-12-25');
    final icon = find.byTooltip('終了日をカレンダーで選択');
    await tester.tap(icon);
    await tester.pumpAndSettle();
    expect(find.text('2026年12月'), findsOneWidget);
    expect(find.text('水'), findsOneWidget);
    await tester.tap(find.byTooltip('前の月'));
    await tester.pumpAndSettle();
    await press(tester, '3');
    await press(tester, 'キャンセル');
    String last() => tester.widget<TextField>(field('終了日')).controller!.text;
    expect(last(), '2026-12-25');
    await tester.tap(icon);
    await tester.pumpAndSettle();
    await press(tester, '2026年12月');
    await press(tester, '2025');
    expect(find.text('2025年12月'), findsOneWidget);
    await press(tester, '3');
    await press(tester, '決定');
    expect(last(), '2025-12-03');
    await close(tester, desk);
  });

  testWidgets('読み取った文字を、画像の横に出し、コピーできる', (tester) async {
    watchClipboard(tester);
    final desk = await editing(tester);
    libraryAnswers(desk);
    await tabTo(tester, find.byType(GridView));
    await key(tester, LogicalKeyboardKey.enter);
    expect(desk.sent('read_text').last, {'place': 'session', 'folder': '2026-12-25_100000', 'image': '0001.png'});
    await drag(tester, find.text('認証の基礎\n利用者が本人であること'));
    await key(tester, LogicalKeyboardKey.keyC, held: LogicalKeyboardKey.controlLeft);
    expect(copied(tester), isNotEmpty);
    expect('認証の基礎\n利用者が本人であること', contains(copied(tester)));

    desk.answers['read_text'] = success({'lines': null});
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(find.textContaining('文字認識の処理待ちです'), findsOneWidget);
    desk.answers['read_text'] = success({
      'lines': ['後から読めた文字'],
    });
    desk.event('reading', {'left': 3, 'unreadable': 0});
    await tester.pumpAndSettle();
    expect(find.text('後から読めた文字'), findsOneWidget);
    desk.answers['read_text'] = success({'lines': <Object?>[]});
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(find.text('文字は検出されませんでした。'), findsOneWidget);
    await close(tester, desk);
  });

  testWidgets('検索と、画像の横の文字は、200%に拡大しても欠けず、名前と明暗の差がある', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final semantics = tester.ensureSemantics();
    final desk = Desk();
    libraryAnswers(desk);
    await open(tester, desk, size: const Size(1200, 800));
    await go(tester, '閲覧');
    await press(tester, '画像');
    await tester.tap(find.byTooltip('開始日をカレンダーで選択'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await press(tester, 'キャンセル');
    await searchFor(tester, '認証');
    for (var i = 0; i < 2; i++) {
      expect(tester.takeException(), isNull);
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      if (i == 0) {
        await tabTo(tester, find.byType(GridView));
        await key(tester, LogicalKeyboardKey.enter);
      }
    }
    expect(find.text('認証の基礎\n利用者が本人であること'), findsOneWidget);
    semantics.dispose();
    await close(tester, desk);
  });
}
