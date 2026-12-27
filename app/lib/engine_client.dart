import 'dart:async';
import 'dart:convert';
import 'dart:io';

const protocolVersion = 1;
const appVersion = '1.0.0';

/// Pythonが「できない」と返した理由。文言は messages.dart が持つ。
class EngineFailure implements Exception {
  const EngineFailure(this.name, [this.detail = const {}]);

  final String name;
  final Map<String, Object?> detail;

  @override
  String toString() => name;
}

class EngineEvent {
  const EngineEvent(this.name, this.data);

  final String name;
  final Map<String, Object?> data;
}

/// 起動したPython。テストでは、本物の代わりを渡す。
abstract interface class EngineProcess {
  int get pid;
  Stream<List<int>> get output;
  Stream<List<int>> get errors;
  Future<int> get exitCode;
  void write(String line);

  /// 終わってよいと伝える。相手は、保存待ちの画像を書き終えてから終わる。
  void end();
  void kill();
}

class _RealProcess implements EngineProcess {
  _RealProcess(this._process) {
    // 相手が落ちた後の書き込みの失敗は exitCode で分かるため、ここでは記録だけの対象にもしない
    unawaited(_process.stdin.done.then<void>((_) {}, onError: (Object _) {}));
  }

  final Process _process;

  @override
  int get pid => _process.pid;
  @override
  Stream<List<int>> get output => _process.stdout;
  @override
  Stream<List<int>> get errors => _process.stderr;
  @override
  Future<int> get exitCode => _process.exitCode;
  @override
  void write(String line) => _process.stdin.writeln(line);
  @override
  void end() => unawaited(_process.stdin.close().then<void>((_) {}, onError: (Object _) {}));
  @override
  void kill() => _process.kill();
}

/// 同梱したPythonを、決まった設定で起動する（DSN-0157、DSN-0158）。
Future<EngineProcess> startBundledEngine({String? home}) async {
  final folder = File(Platform.resolvedExecutable).parent.path;
  final process = await Process.start('$folder\\python\\pythonw.exe', [
    // -E -s: PCの環境変数と、利用者ごとの部品を読まない。-B: 一時ファイルを作らない
    '-E', '-s', '-B', '-X', 'utf8',
    '$folder\\engine\\main.py',
    if (home != null) ...['--home', home],
  ]);
  return _RealProcess(process);
}

enum EngineStatus { preparing, ready, unavailable }

class EngineTiming {
  const EngineTiming({
    this.firstReply = const Duration(seconds: 60),
    this.reply = const Duration(seconds: 15),
    this.ping = const Duration(seconds: 5),
    this.stable = const Duration(minutes: 1),
  });

  final Duration firstReply;
  final Duration reply;
  final Duration ping;

  /// これだけ続けて動いたら、落ちた回数を数え直す。
  final Duration stable;
}

/// Pythonの起動、やり取り、固まったときのやり直し（DSN-0027、DSN-0028）。
class EngineClient {
  EngineClient({
    required Future<EngineProcess> Function() start,
    this.timing = const EngineTiming(),
    void Function(String where, Object error)? onRecord,
  }) : _start = start,
       _record = onRecord ?? ((_, _) {});

  static const maxFailures = 3;

  final Future<EngineProcess> Function() _start;
  final void Function(String where, Object error) _record;
  final EngineTiming timing;

  final _events = StreamController<EngineEvent>.broadcast();
  final _status = StreamController<EngineStatus>.broadcast();
  final _waiting = <int, Completer<Map<String, Object?>>>{};
  EngineProcess? _process;
  Timer? _ping;
  Timer? _stable;
  Timer? _silence;
  int _nextId = 1;
  int _failures = 0;
  bool _closed = false;

  EngineStatus status = EngineStatus.preparing;

  /// 版の確認で受け取った内容。
  Map<String, Object?> hello = const {};

  /// 直前の起動が続かなかった理由。
  String? lastFailure;

  Stream<EngineEvent> get events => _events.stream;
  Stream<EngineStatus> get statuses => _status.stream;
  int? get pid => _process?.pid;

  Future<void> launch() async {
    _setStatus(EngineStatus.preparing);
    final EngineProcess process;
    try {
      process = await _start();
    } on Exception catch (error) {
      _record('launch', error);
      await _failed(null);
      return;
    }
    if (_closed) {
      process.kill();
      return;
    }
    _process = process;
    process.output
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen((line) => _receive(process, line), onError: (Object error) => _record('receive', error));
    process.errors
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(
          (line) => _record('engine_stderr', line.length > 300 ? line.substring(0, 300) : line),
          onError: (Object error) => _record('engine_stderr', error),
        );
    unawaited(
      process.exitCode.then((code) {
        if (identical(_process, process)) {
          _record('engine_exit', code);
          unawaited(_failed(process));
        }
      }),
    );
    try {
      hello = await _send(process, 'hello', {'app': appVersion}, limit: timing.firstReply);
    } on EngineFailure catch (failure) {
      _record('hello', failure);
      lastFailure = failure.name;
      if (identical(_process, process)) {
        await _failed(process);
      }
      return;
    }
    lastFailure = null;
    _stable = Timer(timing.stable, () => _failures = 0);
    _ping = Timer.periodic(timing.ping, (_) => unawaited(_checkAlive(process)));
    _setStatus(EngineStatus.ready);
  }

  /// 指示を送り、返事を待つ。返事に時間の上限はなく、固まったことは生存の確認で見つける。
  Future<Map<String, Object?>> send(String command, [Map<String, Object?> args = const {}]) {
    final process = _process;
    if (process == null || status != EngineStatus.ready) {
      return Future.error(const EngineFailure('engine_stopped'));
    }
    return _send(process, command, args);
  }

  Future<void> close() async {
    _closed = true;
    _stopTimers();
    final process = _process;
    _process = null;
    _failWaiting();
    process?.end();
    await _events.close();
    await _status.close();
  }

  Future<Map<String, Object?>> _send(
    EngineProcess process,
    String command,
    Map<String, Object?> args, {
    Duration? limit,
  }) {
    final id = _nextId++;
    final completer = Completer<Map<String, Object?>>();
    _waiting[id] = completer;
    process.write(jsonEncode({'v': protocolVersion, 'id': id, 'cmd': command, 'args': args}));
    if (limit == null) {
      return completer.future;
    }
    return completer.future.timeout(
      limit,
      onTimeout: () {
        _waiting.remove(id);
        throw const EngineFailure('engine_stopped');
      },
    );
  }

  Future<void> _checkAlive(EngineProcess process) async {
    if (_silence != null) {
      return;
    }
    _silence = Timer(timing.reply, () {
      _record('ping', const EngineFailure('engine_stopped'));
      unawaited(_failed(process));
    });
    try {
      await _send(process, 'ping', const {});
    } on EngineFailure {
      return; // 起動し直しの途中。_failed が扱う
    }
    if (identical(_process, process)) {
      _silence?.cancel();
      _silence = null;
    }
  }

  void _receive(EngineProcess process, String line) {
    if (!identical(_process, process)) {
      return;
    }
    final Map<String, Object?> message;
    try {
      message = jsonDecode(line) as Map<String, Object?>;
      if (message['v'] != protocolVersion) {
        throw const FormatException('version');
      }
      if (message case {'event': final String name, 'data': final Map<String, Object?> data}) {
        _events.add(EngineEvent(name, data));
        return;
      }
      if (message case {'id': final int id, 'ok': true, 'data': final Map<String, Object?> data}) {
        _waiting.remove(id)?.complete(data);
        return;
      }
      if (message case {
        'id': final int id,
        'ok': false,
        'error': final String name,
        'detail': final Map<String, Object?> detail,
      }) {
        _waiting.remove(id)?.completeError(EngineFailure(name, detail));
        return;
      }
      throw const FormatException('shape');
    } on Object catch (error) {
      _record('receive', error is FormatException ? 'format:${error.message}' : error.runtimeType);
      _events.add(const EngineEvent('error', {'error': 'internal_error', 'detail': <String, Object?>{}}));
    }
  }

  Future<void> _failed(EngineProcess? process) async {
    if (_closed || (process != null && !identical(_process, process))) {
      return;
    }
    _process = null;
    _stopTimers();
    process?.kill();
    _failWaiting();
    _failures++;
    if (_failures >= maxFailures) {
      _setStatus(EngineStatus.unavailable);
      return;
    }
    await launch();
  }

  void _failWaiting() {
    final waiting = _waiting.values.toList();
    _waiting.clear();
    for (final completer in waiting) {
      completer.completeError(const EngineFailure('engine_stopped'));
    }
  }

  void _stopTimers() {
    _ping?.cancel();
    _stable?.cancel();
    _silence?.cancel();
    _silence = null;
  }

  void _setStatus(EngineStatus value) {
    status = value;
    if (!_closed) {
      _status.add(value);
    }
  }
}
