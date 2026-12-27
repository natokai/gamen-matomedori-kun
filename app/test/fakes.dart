import 'dart:async';
import 'dart:convert';

import 'package:screen_capture_binder/appearance.dart';
import 'package:screen_capture_binder/binder.dart';
import 'package:screen_capture_binder/engine_client.dart';
import 'package:screen_capture_binder/native.dart';

typedef Json = Map<String, Object?>;

/// 決めたとおりに返事をする、Pythonの代わり。
class FakeEngine implements EngineProcess {
  FakeEngine(this.answer);

  final Json? Function(Json command) answer;
  final written = <Json>[];
  final _output = StreamController<List<int>>();
  final _exit = Completer<int>();
  bool killed = false;

  void say(Object? message) => _output.add(utf8.encode('${message is String ? message : jsonEncode(message)}\n'));

  void crash() => _exit.complete(1);

  @override
  int get pid => 42;
  @override
  Stream<List<int>> get output => _output.stream;
  @override
  Stream<List<int>> get errors => const Stream.empty();
  @override
  Future<int> get exitCode => _exit.future;
  @override
  void write(String line) {
    final command = jsonDecode(line) as Json;
    written.add(command);
    final reply = answer(command);
    if (reply != null) {
      say({'v': 1, 'id': command['id'], ...reply});
    }
  }

  @override
  void end() => kill();

  @override
  void kill() {
    killed = true;
    if (!_exit.isCompleted) {
      _exit.complete(-1);
    }
  }
}

const Json ok = {'ok': true, 'data': <String, Object?>{}};
Json? answerAll(Json command) => ok;

class FakeNative extends Native {
  FakeNative();

  final calls = <String>[];

  void Function(String name)? onCall;
  bool hidden = true;
  bool opens = true;
  String? folder;

  @override
  Future<bool> allowForeground(int pid) async {
    calls.add('allow $pid');
    return true;
  }

  @override
  Future<bool> showBar(int width, int height) async {
    calls.add('bar');
    barSizes.add((width, height));
    onCall?.call('bar');
    return hidden;
  }

  @override
  Future<void> showEditor([Json? saved]) async {
    calls.add('editor');
    shown.add(saved);
    onCall?.call('editor');
  }

  @override
  Future<void> bringToFront() async => calls.add('front');

  @override
  Future<String?> pickFolder() async => folder;

  @override
  Future<bool> openFolder(String path) async {
    calls.add('open $path');
    return opens;
  }

  @override
  Future<bool> openPdf(String path) async {
    calls.add('pdf $path');
    return opens;
  }

  /// 操作バーの窓に頼んだ大きさ。頼んだ順。
  final barSizes = <(int, int)>[];

  /// 大きな窓を出すときに渡された、前の窓。
  final shown = <Json?>[];
  Json? window;

  @override
  Future<Json?> placement() async => window;

  /// 題名の帯が暗いか。
  bool? darkFrame;

  @override
  Future<void> showDarkFrame({required bool dark}) async => darkFrame = dark;
}

const settingsData = <String, Object?>{
  'automatic': true,
  'sensitivity': 'standard',
  'export_folder': null,
  'default_export_folder': r'C:\home\正式版',
  'turn_direction': 'right',
  'max_pages': null,
  'appearance': 'system',
  'zoom': 100,
  'window': null,
};

Json failure(String name, [Json detail = const {}]) => {'ok': false, 'error': name, 'detail': detail};
Json success(Json data) => {'ok': true, 'data': data};

Json pagesData(int count, {Set<int> duplicates = const {}, int unreadable = 0}) => {
  'session': '2026-12-25_100000',
  'unreadable': unreadable,
  'pages': [
    for (var n = 1; n <= count; n++)
      {
        'number': n,
        'source': 'auto',
        'selected': !duplicates.contains(n),
        'duplicate_of': duplicates.contains(n) ? 1 : null,
      },
  ],
};

/// アプリ全体を、偽のPythonと偽の窓で動かす一式。answers に書いた指示だけ、返事を変える。
class Desk {
  Desk({Json settings = const {}, Json? interrupted, int engines = 1, this.look = defaultLook}) {
    for (var i = 0; i < engines; i++) {
      made.add(FakeEngine(_answer));
    }
    answers['select_region'] = success({'selected': true});
    answers['start'] = success({'session': '2026-12-25_100000'});
    answers['hello'] = success({'workspace': r'C:\home\履歴', 'interrupted': interrupted, ...settingsData, ...settings});
  }

  /// 設定のファイルから、先に読んだ、外観と大きさ。
  final Look look;
  final made = <FakeEngine>[];
  final answers = <String, Json?>{};
  final native = FakeNative();
  final records = <String>[];

  /// 設定を変えたら、本物と同じように、変えた後の設定を返す。
  bool echo = false;
  void Function(String name)? onCommand;
  var _next = 0;

  late final client = EngineClient(start: () async => made[_next++]);
  late final binder = Binder(
    client: client,
    native: native,
    look: look,
    onRecord: (where, error) => records.add('$where $error'),
  );

  FakeEngine get engine => made[_next - 1];

  Json? _answer(Json command) {
    final name = command['cmd']! as String;
    onCommand?.call(name);
    if (name == 'set_settings' && echo) {
      return success({...settingsData, ...command['args']! as Json});
    }
    return answers.containsKey(name) ? answers[name] : ok;
  }

  List<Object?> sent(String name) => [
    for (final engine in made)
      for (final command in engine.written)
        if (command['cmd'] == name) command['args'],
  ];

  void event(String name, Json data) => engine.say({'v': 1, 'event': name, 'data': data});

  void state(String state, int count, {String? reason, Json detail = const {}}) => event('state', {
    'state': state,
    'reason': reason,
    'detail': detail,
    'session': '2026-12-25_100000',
    'count': count,
  });
}

Json savedData(List<Json> saved, {String folder = r'C:\home\正式版', int? total, int left = 0}) =>
    success({'folder': folder, 'saved': saved, 'total': total ?? saved.length, 'left': left});

Json sessionsData(List<Json> sessions, {String? folder = r'C:\home\正式版', int? total, int left = 0}) =>
    success({'sessions': sessions, 'folder': folder, 'total': total ?? sessions.length, 'left': left});

Json hitsData(List<Json> hits, {int left = 0}) => success({'hits': hits, 'folder': r'C:\home\正式版', 'left': left});

/// 閲覧と撮影履歴の返事。保存先に2回分、撮影履歴に3回分がある。
void libraryAnswers(Desk desk) {
  desk.answers['list_saved'] = savedData([
    {'name': '2026-12-25_100000_2', 'count': 3, 'cover': '001.png', 'pdf': true},
    {'name': '2026-12-24_090000', 'count': 1, 'cover': '001.png', 'pdf': false},
  ]);
  desk.answers['open_saved'] = success({
    'images': ['001.png', '002.png', '003.png'],
  });
  desk.answers['search'] = hitsData([
    {
      'folder': '2026-12-25_100000_2',
      'image': '002.png',
      'lines': ['認証と認可は、似た言葉です', '認証の基礎'],
    },
    {
      'folder': '2026-12-24_090000',
      'image': '001.png',
      'lines': ['認証コード'],
    },
  ]);
  desk.answers['read_text'] = success({
    'lines': ['認証の基礎', '利用者が本人であること'],
  });
  desk.answers['list_sessions'] = sessionsData([
    {'session': '2026-12-25_100000', 'count': 4, 'pdf': '2026-12-25_100000_2'},
    {'session': '2026-12-25_080000', 'count': 3, 'pdf': null},
    {'session': '2026-12-23_090000', 'count': null, 'pdf': null},
  ]);
}
