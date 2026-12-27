import 'package:flutter/foundation.dart';

import '../binder.dart';
import '../record_table.dart';
import '../search_condition.dart';
import '../worker.dart';

/// 履歴のフォルダにある、1回の撮影。
@immutable
class SessionInfo {
  const SessionInfo(this.id, this.count, this.pdf);

  factory SessionInfo.fromJson(Map<String, Object?> json) =>
      SessionInfo(json['session']! as String, json['count'] as int?, json['pdf'] as String?);

  final String id;

  /// 新しい版のアプリで作られていて、開けないときは null。
  final int? count;

  /// 今の保存先で、この撮影のいちばん新しいPDFのあるフォルダの名前。なければ null。
  final String? pdf;

  String get title => titleOf(id);
  bool get canEdit => (count ?? 0) > 0;

  @override
  bool operator ==(Object other) => other is SessionInfo && other.id == id && other.count == count && other.pdf == pdf;

  @override
  int get hashCode => Object.hash(id, count, pdf);
}

/// 撮影履歴の画面の状態。並べ替えと検索の条件は、ほかの画面へ移っても覚えておく。
class HistoryModel extends Worker {
  HistoryModel(Binder binder) : super(binder, Screen.history);

  /// 条件に合う撮影。読み込む前は null。
  List<SessionInfo>? sessions;

  /// 今の保存先。使えず、PDFがあるかどうか分からなければ null。
  String? exportFolder;
  final order = ValueNotifier(RecordOrder.newest);

  int _all = 0;

  @override
  int? get count => sessions?.length;

  @override
  int? get total => _all;

  @override
  Future<void> load(SearchCondition wanted) async {
    final reply = await binder.client.send('list_sessions', {'query': wanted.words, ...wanted.period});
    sessions = Worker.readList(sessions, reply['sessions'], SessionInfo.fromJson);
    exportFolder = reply['folder'] as String?;
    _all = reply['total']! as int;
    searchedTooEarly = reply['left'] != 0;
  }

  Future<void> open(String session) => run('open_session', () => binder.openSession(session));

  Future<void> delete(SessionInfo session) => run('delete_session', () async {
    binder.trail.clear();
    await binder.client.send('delete_session', {'session': session.id});
    binder.handled(session.id);
    message = '${session.title}の撮影データをごみ箱に移動しました。';
    await reload();
  });

  @override
  void dispose() {
    order.dispose();
    super.dispose();
  }
}
