import 'dart:async';

import 'package:flutter/foundation.dart';

import 'appearance.dart';
import 'engine_client.dart';
import 'messages.dart';
import 'native.dart';

enum Screen { capture, library, history, settings, manual, caution, edit }

class PageInfo {
  const PageInfo({required this.number, required this.selected, required this.duplicate, required this.manual});

  factory PageInfo.fromJson(Map<String, Object?> json) => PageInfo(
    number: json['number']! as int,
    selected: json['selected']! as bool,
    duplicate: json['duplicate_of'] != null,
    manual: json['source'] == 'manual',
  );

  final int number;
  final bool selected;
  final bool duplicate;
  final bool manual;
}

/// 編集のために開いた撮影。
class OpenedSession {
  const OpenedSession({required this.id, required this.pages, required this.unreadable});

  factory OpenedSession.fromJson(Map<String, Object?> json) => OpenedSession(
    id: json['session']! as String,
    pages: [for (final page in json['pages']! as List<Object?>) PageInfo.fromJson(page! as Map<String, Object?>)],
    unreadable: json['unreadable']! as int,
  );

  final String id;
  final List<PageInfo> pages;
  final int unreadable;
}

@immutable
class Settings {
  const Settings({
    this.automatic = true,
    this.sensitivity = 'standard',
    this.turnDirection = 'right',
    this.maxPages,
    this.exportFolder,
    this.defaultExportFolder = '',
    this.appearance = 'system',
  });

  factory Settings.fromJson(Map<String, Object?> json) => Settings(
    automatic: json['automatic']! as bool,
    sensitivity: json['sensitivity']! as String,
    turnDirection: json['turn_direction']! as String,
    maxPages: json['max_pages'] as int?,
    exportFolder: json['export_folder'] as String?,
    defaultExportFolder: json['default_export_folder']! as String,
    appearance: json['appearance']! as String,
  );

  /// 画面が切り替わったら、自動で撮るか。false なら、手動だけで撮る。
  final bool automatic;
  final String sensitivity;
  final String turnDirection;

  /// 自動でめくる上限。「なし」は null。
  final int? maxPages;
  final String? exportFolder;
  final String defaultExportFolder;
  final String appearance;

  /// Pythonに送る形。変えたい項目だけを渡す。保存先の null は、初めの場所を表す。
  Map<String, Object?> changed(Map<String, Object?> values) => {
    'automatic': automatic,
    'sensitivity': sensitivity,
    'turn_direction': turnDirection,
    'max_pages': maxPages,
    'export_folder': exportFolder,
    'appearance': appearance,
    ...values,
  };
}

/// 裏で進む、文字の読み取りの様子。
class Reading {
  const Reading({this.left, this.unreadable = 0, this.failed = false});

  /// 残りの枚数。数え終えていなければ null。
  final int? left;
  final int unreadable;
  final bool failed;

  bool get done => left == 0;

  /// 「見つからない」と「まだ読んでいない」を区別できるように示す（FR-0105）。読み終えていれば、読めない画像だけを知らせる。
  String get text => [
    if (failed)
      messageFor('text_reading_failed')
    else
      switch (left) {
        null => '文字認識の対象を確認しています。',
        0 => '',
        final int left => '文字認識の処理待ちが$left枚あります。',
      },
    if (unreadable > 0) '破損により認識できない画像が$unreadable枚あります。',
  ].join();
}

/// 1枚の画像の場所。Pythonとのやり取りで使う。
@immutable
class ImagePlace {
  const ImagePlace(this.place, this.folder, this.image);

  final String place;
  final String folder;
  final String image;

  /// 何枚目か。名前の番号と同じ。
  int get number => int.parse(image.split('.').first);

  Map<String, Object?> toJson() => {'place': place, 'folder': folder, 'image': image};

  @override
  bool operator ==(Object other) =>
      other is ImagePlace && other.place == place && other.folder == folder && other.image == image;

  @override
  int get hashCode => Object.hash(place, folder, image);
}

/// 「戻る」で離れたところ。マウスの「進む」で、最後に離れたところから順に開き直す（FR-0115）。
class Trail {
  final _left = <(Screen, Future<void> Function())>[];

  /// 離れて [screen] に戻る。そこで「進む」を押したら、[reopen] で開き直す。
  void leave(Screen screen, Future<void> Function() reopen) => _left.add((screen, reopen));

  /// 新しく開いたか、消した。前に離れたところへは、もう進まない。
  void clear() => _left.clear();

  /// [now] で離れたところがなければ、何もしない。
  Future<void> forward(Screen now) async {
    if (_left.isEmpty || _left.last.$1 != now) {
      return;
    }
    final rest = [..._left];
    final (_, reopen) = rest.removeLast();
    await reopen();
    _left // 開くと消えるので、さらに先へ進めるように戻す
      ..clear()
      ..addAll(rest);
  }
}

/// 画面をまたいで使う状態と、Pythonとのやり取り。
/// 知らせは項目ごとに分ける。変わっていないものを見ている部品を、作り直さないため（DSN-0131）。
class Binder {
  Binder({
    required this.client,
    this.native = const Native(),
    Look look = defaultLook,
    void Function(String where, Object error)? onRecord,
  }) : settings = ValueNotifier(Settings(appearance: look.appearance)),
       zoom = ValueNotifier(look.zoom),
       savedWindow = look.window,
       record = onRecord ?? ((_, _) {}) {
    _statuses = client.statuses.listen(_onStatus);
    _events = client.events.listen(_onEvent);
  }

  final EngineClient client;
  final Native native;
  final void Function(String where, Object error) record;
  late final StreamSubscription<EngineStatus> _statuses;
  late final StreamSubscription<EngineEvent> _events;

  final screen = ValueNotifier(Screen.capture);
  final trail = Trail();
  final status = ValueNotifier(EngineStatus.preparing);
  final ValueNotifier<Settings> settings;

  /// 画面の大きさ（%）。すぐに変え、後から設定に残す。
  final ValueNotifier<int> zoom;

  /// 前に閉じたときの大きな窓。
  final Map<String, Object?>? savedWindow;
  final reading = ValueNotifier(const Reading());

  /// 「完了」で終わっていない撮影。最初の起動のときだけ知らせる。
  final interrupted = ValueNotifier<String?>(null);

  /// 編集を閉じたときに戻る画面。
  Screen beforeEdit = Screen.capture;
  OpenedSession? opened;
  String workspace = '';
  bool _started = false;
  Future<void> _changing = Future.value();

  void edit(OpenedSession session) {
    trail.clear();
    opened = session;
    if (screen.value != Screen.edit) {
      beforeEdit = screen.value;
    }
    screen.value = Screen.edit;
  }

  /// 前に撮ったものを、編集の画面で開く。
  Future<void> openSession(String session) async {
    final reply = await client.send('open_session', {'session': session});
    handled(session);
    edit(OpenedSession.fromJson(reply));
  }

  /// 開いたか消した。もう「途中で終わった撮影」として勧めない。
  void handled(String session) {
    if (interrupted.value == session) {
      interrupted.value = null;
    }
  }

  /// 範囲を選ぶ窓などを、Pythonが手前に出せるようにしてから指示を送る。
  Future<Map<String, Object?>> sendWithForeground(String command, [Map<String, Object?> args = const {}]) async {
    final pid = client.pid;
    if (pid != null && !await native.allowForeground(pid)) {
      record('allow', 'refused');
    }
    return client.send(command, args);
  }

  Future<void> changeSettings(Map<String, Object?> values) => updateSettings((_) => values);

  /// 続けて変えても前の変更を消さないよう、1つずつ送る。[values] には、前の変更が済んだ後の設定を渡す。
  Future<void> updateSettings(Map<String, Object?> Function(Settings now) values) {
    final change = _changing.then((_) async {
      final now = settings.value;
      final args = {...now.changed(values(now)), 'zoom': zoom.value, 'window': await native.placement()};
      settings.value = Settings.fromJson(await client.send('set_settings', args));
    });
    _changing = change.then((_) {}, onError: (_) {}); // 失敗は、変えた側が知らせる
    return change;
  }

  /// 閉じる前に、窓の大きさを残す。残せなくても、閉じるのを妨げない。
  Future<void> saveWindow() async {
    if (status.value != EngineStatus.ready) {
      return;
    }
    try {
      await changeSettings(const {}).timeout(const Duration(seconds: 3));
    } on Object catch (error) {
      record('window', error);
    }
  }

  /// 1段階の拡大（1）か縮小（-1）。0なら標準の大きさに戻す。
  void zoomStep(int step) {
    final value = step == 0 ? 100 : zooms[(zooms.indexOf(zoom.value) + step).clamp(0, zooms.length - 1)];
    if (value != zoom.value) {
      zoom.value = value;
      // 残せなくても、画面はもう変わっている。次に設定を変えるときに、いっしょに残る
      unawaited(changeSettings(const {}).catchError((Object error) => record('zoom', error)));
    }
  }

  ImagePlace sessionImage(String session, int number) =>
      ImagePlace('session', session, '${'$number'.padLeft(4, '0')}.png');

  String imagePath(String session, int number) => '$workspace\\$session\\撮ったままの画像\\${'$number'.padLeft(4, '0')}.png';

  String thumbnailPath(String session, int number) => '$workspace\\$session\\縮小した画像\\${'$number'.padLeft(4, '0')}.jpg';

  void _onEvent(EngineEvent event) {
    if (event.name == 'reading') {
      reading.value = Reading(left: event.data['left']! as int, unreadable: event.data['unreadable']! as int);
    } else if (event.name == 'error' && event.data['error'] == 'text_reading_failed') {
      reading.value = const Reading(failed: true);
    }
  }

  void _onStatus(EngineStatus value) {
    reading.value = const Reading();
    if (value == EngineStatus.ready) {
      final hello = client.hello;
      workspace = hello['workspace']! as String;
      settings.value = Settings.fromJson(hello);
      if (!_started) {
        _started = true;
        interrupted.value = (hello['interrupted'] as Map<String, Object?>?)?['session'] as String?;
      }
    }
    status.value = value;
  }

  void dispose() {
    unawaited(_statuses.cancel());
    unawaited(_events.cancel());
    for (final notifier in [screen, status, settings, zoom, reading, interrupted]) {
      notifier.dispose();
    }
  }
}

/// `2026-12-25_100000_2` を「2026-12-25 10:00:00（2）」と表す。
String titleOf(String id) {
  final parts = id.split('_');
  final time = parts[1];
  final clock = '${time.substring(0, 2)}:${time.substring(2, 4)}:${time.substring(4)}';
  return '${parts[0]} $clock${[for (final number in parts.skip(2)) '（$number）'].join()}';
}

/// 失敗を、必ず文言にして返す。想定していないものは記録にも残す。
String explain(Object error, void Function(String where, Object error) record, String where) {
  if (error is EngineFailure) {
    return messageFor(error.name, error.detail);
  }
  record(where, error);
  return messageFor('internal_error');
}
