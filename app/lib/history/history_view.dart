import 'package:flutter/material.dart';

import '../delete_dialog.dart';
import '../record_table.dart';
import '../search_page.dart';
import '../watch.dart';
import '../widgets.dart';
import 'history_model.dart';

/// 撮影履歴の画面。撮ったものを表にまとめ、編集と削除ができる（FR-0089、FR-0092）。
class HistoryView extends StatefulWidget {
  const HistoryView({super.key, required this.model});

  final HistoryModel model;

  @override
  State<HistoryView> createState() => _HistoryViewState();
}

class _HistoryViewState extends State<HistoryView> {
  final _header = FocusNode();

  HistoryModel get model => widget.model;

  @override
  void dispose() {
    _header.dispose();
    super.dispose();
  }

  Future<void> _delete(SessionInfo session) async {
    final agreed = await confirmDelete(
      context,
      title: '撮影データの削除',
      target: '${session.title}　${countText(session.count)}',
      detail: 'この撮影データをごみ箱に移動します。正式版のPDFと画像は削除されません。',
    );
    if (!agreed) {
      return;
    }
    await model.delete(session);
    // 押したボタンがなくなるので、操作しているところを決まった場所に移す
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _header.requestFocus();
      }
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SearchPage(
      title: '撮影履歴',
      model: model,
      child: Watch(
        on: model,
        read: () => (model.sessions, model.exportFolder, model.message == null, model.condition.isEmpty),
        builder: (_, shown) => switch (shown) {
          (null, _, final loading, _) => loading ? const PageLine([Text('読み込み中です。')]) : const SizedBox(),
          ([], _, _, final all) => PageLine([Text(all ? '撮影データはありません。' : '条件に一致する撮影データはありません。')]),
          (final List<SessionInfo> sessions, final folder, _, _) => _table(sessions, folder),
        },
      ),
    ),
  );

  Widget _table(List<SessionInfo> sessions, String? exportFolder) => RecordTable<SessionInfo>(
    columns: recordColumns(
      idOf: (session) => session.id,
      hasPdf: (session) => session.pdf != null,
      link: (session) => PdfLink(
        title: session.title,
        onOpen: switch ((exportFolder, session.pdf)) {
          (final String folder, final String pdf) => () => model.openPdf(folder, pdf),
          _ => null,
        },
        none: exportFolder == null ? '確認不可' : 'PDF未作成',
      ),
      countOf: (session) => session.count,
    ),
    records: sessions,
    order: model.order,
    idOf: (session) => session.id,
    actions: _actions,
    headerFocus: _header,
  );

  Widget _actions(SessionInfo session) => Watch(
    on: model,
    read: () => model.working,
    builder: (_, working) {
      final edit = OutlinedButton(
        onPressed: session.canEdit && !working ? () => model.open(session.id) : null,
        child: Text('編集', semanticsLabel: '${session.title}を編集'),
      );
      return RecordActions(
        children: [
          if (session.count == null) Tooltip(message: '新しいバージョンのアプリで作成されています', child: edit) else edit,
          OutlinedButton(
            onPressed: working ? null : () => _delete(session),
            child: Text('削除', semanticsLabel: '${session.title}を削除'),
          ),
        ],
      );
    },
  );
}
