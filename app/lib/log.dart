import 'dart:io';

/// Flutter側の失敗の記録。日時、種類、起きた場所だけを書く（DSN-0155）。
class AppLog {
  static const _limit = 2500000;

  File? _file;
  final _early = <String>[];

  /// 履歴のフォルダが分かるまでの分は、ためておいて後から書く。
  void open(String workspace) {
    _file = File('$workspace\\ログ\\app.log');
    _early.forEach(_write);
    _early.clear();
  }

  void record(String where, Object error) {
    final what = error is String || error is int ? '$error' : _nameOf(error);
    final line = '${DateTime.now().toIso8601String()} $where $what\n';
    if (_file == null) {
      if (_early.length < 100) {
        _early.add(line);
      }
      return;
    }
    _write(line);
  }

  // 例外の文言には、画面やファイルの内容が入りうる。名前のある失敗だけを、名前で書く
  String _nameOf(Object error) =>
      error is Exception && !error.toString().contains(' ') ? '$error' : '${error.runtimeType}';

  void _write(String line) {
    final file = _file!;
    try {
      file.parent.createSync(recursive: true);
      if (file.existsSync() && file.lengthSync() > _limit) {
        file.renameSync('${file.path}.1');
      }
      file.writeAsStringSync(line, mode: FileMode.append);
    } on FileSystemException catch (error) {
      // 記録できないことで、撮影を止めない。原因を追えるよう標準エラーには残す
      stderr.writeln('log ${error.osError?.errorCode}');
    }
  }
}
