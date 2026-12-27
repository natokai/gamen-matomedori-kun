import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

/// 選べる外観。押すたびに、この順に替わる。名前は、設定に書くものと同じ。
const appearances = {'dark': 'ダーク', 'system': 'システム', 'light': 'ライト'};

ThemeMode themeModeOf(String appearance) => switch (appearance) {
  'light' => ThemeMode.light,
  'dark' => ThemeMode.dark,
  _ => ThemeMode.system,
};

/// 画面の大きさの段階（%）。
const zooms = [50, 75, 90, 100, 110, 125, 150, 175, 200];

/// 見た目。window は、前に閉じたときの大きな窓。まだなければ null。
typedef Look = ({String appearance, int zoom, Map<String, Object?>? window});

const Look defaultLook = (appearance: 'system', zoom: 100, window: null);

/// 前に閉じたときの見た目。Pythonの返事を待つと、途中で見た目が変わるため、設定のファイルを読むだけ読む（DSN-0125）。
/// 読めなければ初めの値とする。読めないことは、Pythonが同じファイルを読んで知らせる。
Look savedLook(String home) {
  try {
    final data = jsonDecode(File('$home\\履歴\\settings.json').readAsStringSync());
    if (data is Map<String, Object?>) {
      return (
        appearance: appearances.keys.firstWhere((name) => name == data['appearance'], orElse: () => 'system'),
        zoom: zooms.firstWhere((zoom) => zoom == data['zoom'], orElse: () => 100),
        window: switch (data['window']) {
          final Map<String, Object?> window => window,
          _ => null,
        },
      );
    }
  } on FileSystemException {
    return defaultLook;
  } on FormatException {
    return defaultLook;
  }
  return defaultLook;
}
