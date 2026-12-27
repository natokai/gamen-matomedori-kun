import 'package:flutter/foundation.dart';

import '../binder.dart';
import 'manual_text.dart';

/// マニュアルの画面の状態。目次から章を開き、目次に戻る。
class ManualModel {
  ManualModel(this._trail);

  final Trail _trail;

  /// 開いている章。目次を出しているときは null。
  final opened = ValueNotifier<Chapter?>(null);

  /// 最後に開いた章。目次に戻ったときに、そこから続ける。
  Chapter? last;

  void open(Chapter chapter) {
    _trail.clear();
    opened.value = last = chapter;
  }

  /// 左上の「←」、Esc、マウスの「戻る」。
  void back() {
    if (opened.value case final Chapter chapter) {
      _trail.leave(Screen.manual, () async => open(chapter));
      opened.value = null;
    }
  }

  void dispose() => opened.dispose();
}
