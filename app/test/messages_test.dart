import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:screen_capture_binder/messages.dart';

void main() {
  // 利用者の操作では起きない、プログラムの誤り。決まった文言を使う
  const programErrors = {'internal_error', 'invalid_args', 'unknown_command', 'invalid_region', 'invalid_session'};

  test('Pythonが使う失敗の名前には、すべて文言がある', () {
    final names = {
      for (final file in Directory('../engine').listSync(recursive: true).whereType<File>())
        if (file.path.endsWith('.py') && !file.path.contains('tests'))
          for (final match in RegExp(r'Failure\(\s*"(\w+)"').allMatches(file.readAsStringSync())) match[1]!,
    };
    expect(names, contains('disk_full'));
    final fallback = messageFor('internal_error');
    for (final name in names.difference(programErrors)) {
      expect(messageFor(name, const {'folder': 'D:', 'count': 1}), isNot(fallback), reason: name);
    }
  });

  test('アプリの中で起きる失敗にも、文言がある', () {
    for (final name in ['start_failed', 'capture_failed', 'pdf_not_opened', 'folder_not_opened', 'not_saved']) {
      expect(messageFor(name), isNot(messageFor('internal_error')), reason: name);
    }
  });

  test('一時停止の理由と、撮影中の知らせにも、文言がある', () {
    final fallback = messageFor('internal_error');
    for (final name in [
      'screen_changed',
      'pc_locked',
      'capture_protected',
      'black_screen',
      'unsettled',
      'last_page',
      'page_limit',
    ]) {
      expect(messageFor(name), isNot(fallback), reason: name);
    }
  });

  test('文言に、埋め忘れや空の値が出ない', () {
    expect(messageFor('disk_full', {'saved': 12}), contains('12枚目まで保存されています'));
    expect(messageFor('page_limit', {'saved': 300, 'limit': 300}), contains('上限の300枚'));
    expect(messageFor('disk_full'), isNot(contains('null')));
    expect(messageFor('export_folder_unavailable', {'folder': 'D:/講義'}), contains('D:/講義'));
  });
}
