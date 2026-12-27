import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import '../binder.dart';
import '../engine_client.dart';
import '../messages.dart';

/// 操作バーの幅。
const barWidth = 760.0;

/// 「START」を押した後、撮り始めるまでに数える数。
const countdown = 3;

/// chosen は範囲を選び終えて「START」を待つ間、counting は撮り始めるまで数えている間。
enum Phase { preparing, idle, chosen, counting, capturing, paused, unavailable }

/// 窓の形。opening は操作バーに、closing は大きな窓に変えている間。
enum WindowShape { page, opening, bar, closing }

/// 知らせに付けるボタン。
enum NoticeAction { openInterrupted, close }

class Notice {
  const Notice(this.text, {this.actions = const [NoticeAction.close], this.until});

  final String text;
  final List<NoticeAction> actions;

  /// この知らせが届いたら、自動で消す。
  final String? until;
}

/// 撮影の画面と操作バーの状態（DSN-0045、DSN-0176）。
class CaptureModel extends ChangeNotifier {
  CaptureModel(this.binder) {
    binder.status.addListener(_onStatus);
    binder.interrupted.addListener(_onInterrupted);
    binder.zoom.addListener(_onZoom);
    _events = binder.client.events.listen(_onEvent);
    _phase = _phaseOf(binder.status.value);
  }

  final Binder binder;
  late final StreamSubscription<EngineEvent> _events;
  late Phase _phase;
  String? _session;
  bool _working = false;
  bool _resuming = false;
  bool _turnPages = false;

  /// 撮影の画面の「START」を押してから、撮り始めるか、やめるまで。
  bool _starting = false;
  Timer? _timer;
  int _left = countdown;

  WindowShape _shape = WindowShape.page;
  double _barHeight = 0;
  bool _toldCaptured = false;

  WindowShape get shape => _shape;
  Phase get phase => _phase;
  String? get session => _session;
  int count = 0;
  int? lastPage;
  Notice? notice;

  /// 返事を待っている間は、二重に押させない。
  bool get working => _working;

  /// 画面が切り替わったら、自動で撮るか（FR-0001）。
  bool get automatic => binder.settings.value.automatic;

  /// ページも自動でめくるか。覚えず、毎回オフから始める（FR-0004）。手動だけで撮るときは、めくらない。
  bool get turnPages => _turnPages && automatic;

  bool get isCapturing => _phase == Phase.capturing || _phase == Phase.paused;

  /// 範囲を選び終えて、まだ撮り始めていない。
  bool get isWaiting => _phase == Phase.chosen || _phase == Phase.counting;

  /// 撮り始めるまでの秒数を示している。
  bool get isCountingDown => _phase == Phase.counting && _left > 0;

  String? get statusText => switch (_phase) {
    Phase.preparing => '起動処理中です',
    Phase.idle => null,
    Phase.chosen => '「START」を押すと、$countdown秒後に撮影を開始します',
    Phase.counting when _left == 0 => '撮影を開始しています',
    Phase.counting => '$_left秒後に撮影を開始します',
    Phase.capturing when !automatic => '手動撮影中　$count枚',
    Phase.capturing => turnPages ? '撮影中（自動ページ送り）　$count枚' : '撮影中　$count枚',
    Phase.paused when _resuming => '再開処理中です',
    Phase.paused => '一時停止中　$count枚',
    Phase.unavailable => messageFor('engine_unavailable'),
  };

  void setTurnPages(bool value) {
    _turnPages = value;
    notifyListeners();
  }

  Future<void> changeSetting(String name, Object? value) async {
    try {
      await binder.changeSettings({name: value});
    } on Object catch (error) {
      notice = Notice(explain(error, binder.record, 'settings'));
      notifyListeners();
    }
  }

  /// 操作バーを押したとき。手前のままだとめくれないため、相手を手前に戻す。
  /// ボタンを押したなら、その処理が終わってから戻す（_run）。
  void touched() => scheduleMicrotask(() {
    if (!_working) {
      unawaited(_returnToPage());
    }
  });

  /// 操作バーを使い終えたら、めくる相手を手前に戻す（DSN-0069）。戻せなければ、Pythonが止めて知らせる。
  /// 撮影中かどうかは、Pythonが決める。状態の知らせは、返事より遅れて届くことがあるため。
  Future<void> _returnToPage() async {
    if (!turnPages || _session == null) {
      return;
    }
    try {
      await binder.sendWithForeground('focus_page');
    } on Object catch (error) {
      binder.record('focus_page', error); // 手前に戻らなければ、めくる前に止まって知らせる
    }
  }

  /// 撮影の画面の「START」と、操作バーの「撮影範囲を変更」。範囲を選んでから、操作バーの「START」を待つ。
  /// 選び直すのをやめたら、前の範囲のままになる。
  Future<void> chooseRegion() => _run(() async {
    notice = null;
    _starting = true;
    await _setCompact(true); // 大きな窓で、選びたいところを隠さない
    final reply = await binder.sendWithForeground('select_region');
    _starting = reply['selected']! as bool;
    if (!_starting) {
      await _setCompact(false);
    }
    await binder.native.bringToFront();
    // 待つ間にPythonが落ちていたら、進まない
    if (_starting) {
      _phase = Phase.chosen;
    }
  });

  /// 操作バーの「START」。撮り始めるまで数える。数えている間は、どのボタンも押せない（FR-0012）。
  void countDown() {
    _phase = Phase.counting;
    _left = countdown;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    notifyListeners();
  }

  void _tick() {
    _left--;
    if (_left == 0) {
      _timer?.cancel();
      unawaited(_start());
    }
    notifyListeners();
  }

  /// 選んだ範囲を撮り始める。
  Future<void> _start() => _run(() async {
    count = 0;
    lastPage = null;
    try {
      final reply = await binder.client.send('start', {'turn_pages': turnPages});
      _session = reply['session']! as String;
      _starting = false;
      if (_phase == Phase.counting) {
        _phase = Phase.capturing; // 状態の知らせは、返事より遅れて届くことがある
      }
    } on EngineFailure catch (failure) {
      if (failure.name != 'engine_stopped') {
        _starting = false;
        _phase = Phase.idle;
      }
      rethrow;
    }
  });

  Future<void> snap() => _run(() => binder.client.send('snap'));

  Future<void> pause() => _run(() => binder.client.send('pause'));

  Future<void> resume() => _run(() async {
    _resuming = true;
    notifyListeners();
    try {
      await binder.client.send('resume');
      notice = null;
    } finally {
      _resuming = false;
    }
  });

  /// 「完了」か、窓の「閉じる」。撮り始める前に窓を閉じたら、やめて撮影の画面に戻る。
  Future<void> finish() => _run(() async {
    if (isWaiting) {
      _timer?.cancel();
      _starting = false;
      _phase = Phase.idle;
      await binder.client.send('drop_region');
      return;
    }
    final reply = await binder.client.send('finish');
    _session = null;
    _turnPages = false;
    _phase = Phase.idle;
    if (reply['session'] == null) {
      notice = Notice(messageFor('no_pages'));
      return;
    }
    notice = null;
    binder.edit(OpenedSession.fromJson(reply));
  });

  /// 前に撮ったものを、編集の画面で開く。
  Future<void> open(String session) => _run(() => binder.openSession(session));

  void closeNotice() {
    binder.interrupted.value = null;
    notice = null;
    notifyListeners();
  }

  Future<void> act(NoticeAction action) async => switch (action) {
    NoticeAction.openInterrupted => await open(binder.interrupted.value!),
    NoticeAction.close => closeNotice(),
  };

  void _onZoom() => fitBar(_barHeight);

  /// 操作バーの中身の高さを受け取る。もう操作バーになっていれば、窓を合わせる。
  void fitBar(double height) {
    _barHeight = height;
    if (_shape == WindowShape.bar) {
      unawaited(_showBar());
    }
  }

  /// 操作バーの窓を、中身の高さと、画面の大きさに合わせる。
  Future<void> _showBar() async {
    final scale = binder.zoom.value / 100;
    final hidden = await binder.native.showBar((barWidth * scale).round(), (_barHeight * scale).ceil());
    if (!hidden && !_toldCaptured) {
      _toldCaptured = true; // 黙って続けず、写り込むことを知らせる（FR-0025）
      _tell('window_captured', const {});
    }
  }

  /// 撮影中と、範囲を選んでから撮り始めるまでは、小さな操作バーにする。
  /// 大きさを変える間は、中身を出さない。変わる途中の大きさに、前後の中身が一瞬出るのを防ぐ。
  /// 操作バーの高さは、窓を変える前に測っておく（BarRuler）。開いてから伸び縮みするのを防ぐ。
  Future<void> _setCompact(bool value) async {
    final next = value ? WindowShape.bar : WindowShape.page;
    if (_shape == next) {
      return;
    }
    _shape = value ? WindowShape.opening : WindowShape.closing;
    notifyListeners();
    if (SchedulerBinding.instance.framesEnabled) {
      await SchedulerBinding.instance.endOfFrame; // 最小化している間は、描かれないので待たない
    }
    await (value ? _showBar() : binder.native.showEditor());
    _shape = next;
    notifyListeners();
  }

  Future<void> _run(Future<void> Function() work) async {
    if (_working) {
      return;
    }
    _working = true;
    notifyListeners();
    try {
      await work();
      await _returnToPage();
    } on Object catch (error) {
      // 落ちたときの知らせは、起動し直してから出す
      if (error is! EngineFailure || error.name != 'engine_stopped') {
        notice = Notice(explain(error, binder.record, 'capture'));
        _starting = _starting && isWaiting;
      }
    } finally {
      await _setCompact(_session != null || isWaiting);
      _working = false;
      notifyListeners();
    }
  }

  void _onEvent(EngineEvent event) {
    switch (event.name) {
      case 'state':
        _onState(event.data);
      case 'page_saved':
        count = event.data['count']! as int;
        lastPage = event.data['page']! as int;
      case 'unsettled':
        notice = Notice(messageFor('unsettled'), until: 'settled');
      case 'black_screen':
        notice = Notice(messageFor('black_screen'), until: 'black_screen_gone');
      case 'settled' || 'black_screen_gone':
        if (notice?.until == event.name) {
          notice = null;
        }
      case 'error':
        _tell(event.data['error']! as String, event.data['detail']! as Map<String, Object?>);
      default:
        return;
    }
    notifyListeners();
  }

  void _onState(Map<String, Object?> data) {
    _session = data['session']! as String;
    count = data['count']! as int;
    final reason = data['reason'] as String?;
    if (data['state'] == 'paused') {
      _phase = Phase.paused;
      if (reason != null) {
        // 自分で止めたときは、操作バーの表示だけで分かる
        notice = reason == 'user' ? null : Notice(_reasonFor(reason, data['detail']! as Map<String, Object?>));
      }
    } else {
      _phase = Phase.capturing;
    }
  }

  static String _reasonFor(String reason, Map<String, Object?> detail) =>
      reason == 'internal_error' ? messageFor('capture_failed') : messageFor(reason, detail);

  void _tell(String name, Map<String, Object?> detail) {
    notice = Notice(messageFor(name, detail));
    notifyListeners();
  }

  void _onInterrupted() {
    if (binder.interrupted.value != null) {
      _offerInterrupted();
    } else if (notice?.actions.contains(NoticeAction.openInterrupted) ?? false) {
      notice = null; // 開いたか消した撮影を、勧め続けない
    }
    notifyListeners();
  }

  void _offerInterrupted() => notice = Notice(
    messageFor('session_interrupted'),
    actions: const [NoticeAction.openInterrupted, NoticeAction.close],
  );

  void _onStatus() {
    _phase = _phaseOf(binder.status.value);
    if (_phase != Phase.idle) {
      _timer?.cancel();
      notice = null;
    } else if (_session case final String session) {
      unawaited(_reopen(session));
    } else if (_starting) {
      _starting = false;
      notice = Notice(messageFor('start_failed'));
    }
    if (_session == null && !_working) {
      unawaited(_setCompact(false));
    }
    notifyListeners();
  }

  /// Pythonが起動し直した。撮影中だったものを、一時停止した状態で開く。自動では再開しない（FR-0042）。
  Future<void> _reopen(String session) async {
    try {
      final reply = await binder.client.send('reopen_capture', {'session': session});
      count = reply['count']! as int;
      final turned = turnPages ? '自動ページ送りはオフに戻りました。' : '';
      _turnPages = false;
      notice = Notice('${messageFor('engine_stopped', {'saved': count})}$turned');
    } on Object catch (error) {
      binder.record('reopen', error);
      _session = null;
      await _setCompact(false);
      binder.interrupted.value = session;
    }
    notifyListeners();
  }

  Phase _phaseOf(EngineStatus status) => switch (status) {
    EngineStatus.preparing => Phase.preparing,
    EngineStatus.ready => Phase.idle,
    EngineStatus.unavailable => Phase.unavailable,
  };

  @override
  void dispose() {
    _timer?.cancel();
    binder.status.removeListener(_onStatus);
    binder.interrupted.removeListener(_onInterrupted);
    binder.zoom.removeListener(_onZoom);
    unawaited(_events.cancel());
    super.dispose();
  }
}
