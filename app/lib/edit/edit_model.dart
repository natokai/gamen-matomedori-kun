import 'dart:async';

import 'package:flutter/foundation.dart';

import '../binder.dart';
import '../engine_client.dart';
import '../messages.dart';

/// ある時点の、並び順と選択。
@immutable
class Arrangement {
  const Arrangement(this.order, this.selected);

  final List<int> order;
  final Set<int> selected;

  List<int> get selectedInOrder => [
    for (final number in order)
      if (selected.contains(number)) number,
  ];
}

enum ExportState { none, running, done, failed }

/// 編集画面の状態（DSN-0080）。決まりはPythonが持ち、ここでは表示と操作だけを受け持つ。
class EditModel extends ChangeNotifier {
  EditModel(this._binder, OpenedSession session)
    : id = session.id,
      pages = {for (final page in session.pages) page.number: page} {
    _now = _saved = Arrangement(
      [for (final page in session.pages) page.number],
      {
        for (final page in session.pages)
          if (page.selected) page.number,
      },
    );
    if (session.unreadable > 0) {
      message = messageFor('page_unreadable', {'count': session.unreadable});
    }
    _events = _binder.client.events.listen(_onEvent);
    _statuses = _binder.client.statuses.listen(_onStatus);
  }

  static const _historyLimit = 200;

  final Binder _binder;
  final String id;
  final Map<int, PageInfo> pages;
  late final StreamSubscription<EngineEvent> _events;
  late final StreamSubscription<EngineStatus> _statuses;
  final _history = <Arrangement>[];
  late Arrangement _now;
  late Arrangement _saved;
  Future<void>? _saving;
  bool _reopening = false;
  bool _closing = false;

  /// 操作している画像の、並び順での場所。
  final current = ValueNotifier(0);

  /// 1枚を大きく見ているか。
  bool viewing = false;

  ExportState export = ExportState.none;
  int exportDone = 0;
  int exportTotal = 0;

  /// 書き出す前に、文字の読み取りを待っている。
  bool waitingForText = false;

  /// 直前の保存先。知らせに、開くためのリンクを付ける。
  String? exportFolder;

  /// 知らせの文。exportFolderMissing のときは、保存先を選び直すボタンを付ける。
  String? message;
  bool exportFolderMissing = false;

  List<int> get order => _now.order;
  int get selectedCount => _now.selected.length;
  bool isSelected(int number) => _now.selected.contains(number);
  bool get canUndo => _history.isNotEmpty;
  bool get canExport => selectedCount > 0 && export != ExportState.running && !_reopening;

  /// 前の画面に戻れるか。書き出している間は戻れない。
  bool get canLeave => export != ExportState.running && !_closing;

  void view(int index) {
    _binder.trail.clear();
    if (order.isNotEmpty) {
      current.value = index;
      viewing = true;
      notifyListeners();
    }
  }

  void stopViewing() {
    viewing = false;
    notifyListeners();
  }

  void toggle(int number) => _change(
    Arrangement(_now.order, isSelected(number) ? ({..._now.selected}..remove(number)) : {..._now.selected, number}),
  );

  void closeMessage() {
    message = null;
    exportFolder = null;
    exportFolderMissing = false;
    notifyListeners();
  }

  void selectAll() => _change(Arrangement(_now.order, _now.order.toSet()));

  void selectNone() => _change(Arrangement(_now.order, const {}));

  /// [number] を、[target] のある場所へ動かす。
  void move(int number, int target) {
    final from = _now.order.indexOf(number);
    if (from == target || target < 0 || target >= _now.order.length) {
      return;
    }
    final order = [..._now.order]..removeAt(from);
    order.insert(target, number);
    _change(Arrangement(order, _now.selected));
  }

  void undo() {
    if (_history.isEmpty) {
      return;
    }
    _now = _history.removeLast();
    unawaited(save());
    notifyListeners();
  }

  /// 返事が来るまで次を送らず、その間の変更は最後の状態だけを送る（DSN-0030）。
  Future<void> save() => _saving ??= _saveLoop().whenComplete(() => _saving = null);

  Future<void> exportFiles() async {
    if (!canExport) {
      return;
    }
    export = ExportState.running;
    exportDone = 0;
    waitingForText = false;
    exportTotal = selectedCount;
    message = null;
    exportFolder = null;
    exportFolderMissing = false;
    notifyListeners();
    try {
      await save();
      final reply = await _binder.client.send('export');
      exportFolder = reply['folder']! as String;
      export = ExportState.done;
      final withoutText = reply['without_text']! as int;
      message = [
        'PDFと画像を保存しました（$exportTotal枚）。',
        if (withoutText > 0) 'うち$withoutText枚は文字を認識できなかったため、PDF内の検索対象になりません。',
      ].join();
    } on Object catch (error) {
      export = ExportState.failed;
      exportFolderMissing = error is EngineFailure && error.name == 'export_folder_unavailable';
      message = error is EngineFailure && error.name == 'engine_stopped'
          ? messageFor('export_failed')
          : explain(error, _binder.record, 'export');
    }
    notifyListeners();
  }

  Future<void> chooseExportFolderAgain() async {
    try {
      final folder = await _binder.native.pickFolder();
      if (folder == null) {
        return;
      }
      await _binder.changeSettings({'export_folder': folder});
    } on Object catch (error) {
      message = explain(error, _binder.record, 'pick_folder');
      notifyListeners();
      return;
    }
    await exportFiles();
  }

  Future<void> openExportFolder() async {
    final folder = exportFolder;
    if (folder != null && !await _binder.native.openFolder(folder)) {
      message = messageFor('folder_not_opened', {'folder': folder});
      notifyListeners();
    }
  }

  /// 編集を終えて、[next] か、開く前の画面に移る。変更は、送り終えてから閉じる。
  Future<void> close([Screen? next]) async {
    if (_closing) {
      return;
    }
    _closing = true;
    await save();
    try {
      await _binder.client.send('close_session');
    } on EngineFailure catch (failure) {
      _binder.record('close_session', failure); // 起動し直した後なら、もう開いていない
    }
    _binder.opened = null;
    _binder.screen.value = next ?? _binder.beforeEdit;
  }

  void _change(Arrangement next) {
    _history.add(_now);
    if (_history.length > _historyLimit) {
      _history.removeAt(0);
    }
    _now = next;
    unawaited(save());
    notifyListeners();
  }

  Future<void> _saveLoop() async {
    while (!identical(_now, _saved) && !_reopening) {
      final sending = _now;
      try {
        await _binder.client.send('arrange', {'order': sending.order, 'selected': sending.selectedInOrder});
        _saved = sending;
      } on EngineFailure catch (failure) {
        if (failure.name == 'engine_stopped') {
          return; // 起動し直してから、最後の状態を送る
        }
        // 受け付けられなかった。保存されている内容に表示を戻す
        _binder.record('arrange', failure);
        _now = _saved;
        _history.clear();
        message = messageFor('not_saved');
        notifyListeners();
        return;
      }
    }
  }

  void _onEvent(EngineEvent event) {
    if (event.name == 'export_progress' || event.name == 'export_reading') {
      waitingForText = event.name == 'export_reading';
      exportDone = event.data['done']! as int;
      exportTotal = event.data['total']! as int;
      notifyListeners();
    }
  }

  /// Pythonが起動し直したら、同じ撮影を開き直し、最後の状態を送る。
  void _onStatus(EngineStatus status) {
    if (status == EngineStatus.ready) {
      unawaited(_reopen());
    } else {
      _reopening = true;
      if (status == EngineStatus.unavailable) {
        message = messageFor('engine_unavailable');
      }
    }
    notifyListeners();
  }

  Future<void> _reopen() async {
    try {
      await _binder.client.send('open_session', {'session': id});
      _reopening = false;
      await save();
    } on Object catch (error) {
      message = explain(error, _binder.record, 'reopen_edit');
    }
    notifyListeners();
  }

  @override
  void dispose() {
    unawaited(_events.cancel());
    unawaited(_statuses.cancel());
    current.dispose();
    super.dispose();
  }
}
