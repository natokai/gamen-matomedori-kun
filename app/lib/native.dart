import 'package:flutter/services.dart';

/// Windowsの窓とフォルダの操作（app/windows/runner/native_window.cpp）。
class Native {
  const Native();

  static const _channel = MethodChannel('binder/native');

  /// 相手の窓を手前に出す権利を渡す。次の入力で失効するため、操作のたびに渡す（DSN-0069）。
  Future<bool> allowForeground(int pid) async => await _channel.invokeMethod<bool>('allow', pid) ?? false;

  /// 操作バーにする。撮影に写らない設定を付けられたかを返す。
  Future<bool> showBar(int width, int height) async =>
      await _channel.invokeMethod<bool>('bar', {'width': width, 'height': height}) ?? false;

  /// 大きな窓にする。操作バーにする前の大きさと位置に戻す。初めて出すときは、前に閉じたときの窓 [saved] に合わせる。
  Future<void> showEditor([Map<String, Object?>? saved]) => _channel.invokeMethod<void>('editor', saved);

  /// 大きな窓の位置、大きさ、最大化しているか。次に開くときのために、そのまま設定に残す。
  Future<Map<String, Object?>?> placement() => _channel.invokeMapMethod<String, Object?>('placement');

  Future<void> bringToFront() => _channel.invokeMethod<bool>('front');

  /// 選ばずに閉じたら null。
  Future<String?> pickFolder() => _channel.invokeMethod<String>('pickFolder');

  /// 題名の帯の明暗を、画面に合わせる。
  Future<void> showDarkFrame({required bool dark}) => _channel.invokeMethod<void>('darkFrame', dark);

  /// 保存先のPDFを、PCで決めてあるアプリで、別の窓に開く。
  Future<bool> openPdf(String path) async => await _channel.invokeMethod<bool>('openPdf', path) ?? false;

  Future<bool> openFolder(String path) async => await _channel.invokeMethod<bool>('openFolder', path) ?? false;
}
