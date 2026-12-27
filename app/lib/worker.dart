import 'dart:async';

import 'package:flutter/foundation.dart';

import 'binder.dart';
import 'engine_client.dart';
import 'search_condition.dart';

/// 閲覧と撮影履歴の状態の土台。一覧の検索と、1つずつ行う処理、その結果の知らせを受け持つ。
abstract class Worker extends ChangeNotifier {
  Worker(this.binder, this._screen) {
    binder.screen.addListener(_onShown);
    binder.status.addListener(_onShown);
  }

  final Binder binder;
  final Screen _screen;

  /// 返事を待っている間は、二重に押させない。
  bool working = false;
  String? message;

  /// 知らせのもとになった失敗の名前。
  String? failure;

  /// 最後に求められた条件。ほかの画面へ移っても覚えておく。
  SearchCondition asked = const SearchCondition();

  /// 今の一覧の条件。
  SearchCondition condition = const SearchCondition();

  /// 読み直しを待っている。
  bool _waiting = false;

  /// キーワードで検索したときに、まだ読み取っていない画像があった。
  bool searchedTooEarly = false;

  /// 一覧に出している件数。出していなければ null。
  int? get count;

  /// 条件で絞り込む前の件数。分からなければ null。
  int? get total;

  /// [wanted] に合う一覧を読む。失敗したら、例外を出す。
  @protected
  Future<void> load(SearchCondition wanted);

  void search(SearchCondition wanted) {
    asked = wanted;
    refresh();
  }

  /// 最後に求められた条件で読む。ほかの処理の間は待ち、その間に条件が何度変わっても、最後の1回だけを読む。
  void refresh() {
    _waiting = true;
    _next();
  }

  void _next() {
    if (_waiting && !working) {
      _waiting = false;
      final wanted = asked;
      unawaited(
        run('search', () async {
          await load(wanted);
          condition = wanted;
        }),
      );
    }
  }

  /// 今の条件で読み直す。
  @protected
  Future<void> reload() async {
    try {
      await load(condition);
    } on Object catch (error) {
      tell(error, 'load');
    }
  }

  /// 画面を出したとき。前に見たときから、増えたり消えたりしていることがある。
  void _onShown() {
    if (binder.screen.value == _screen && binder.status.value == EngineStatus.ready) {
      refresh();
    }
  }

  Future<void> openPdf(String folder, String name) => run('open_pdf', () async {
    if (!await binder.native.openPdf('$folder\\$name\\$name.pdf')) {
      throw const EngineFailure('pdf_not_opened');
    }
  });

  Future<void> run(String where, Future<void> Function() work) async {
    if (working) {
      return;
    }
    working = true;
    clearMessage();
    notifyListeners();
    try {
      await work();
    } on Object catch (error) {
      tell(error, where);
    } finally {
      working = false;
      notifyListeners();
      _next();
    }
  }

  void clearMessage() {
    message = null;
    failure = null;
  }

  void tell(Object error, String where) {
    failure = error is EngineFailure ? error.name : null;
    message = explain(error, binder.record, where);
  }

  @override
  void dispose() {
    binder.screen.removeListener(_onShown);
    binder.status.removeListener(_onShown);
    super.dispose();
  }

  /// 中身が同じなら [before] を返す。変わっていない一覧を作り直さないため。
  static List<T> readList<T>(List<T>? before, Object? items, T Function(Map<String, Object?>) read) {
    final list = [for (final item in items! as List<Object?>) read(item! as Map<String, Object?>)];
    return before != null && listEquals(before, list) ? before : list;
  }
}
