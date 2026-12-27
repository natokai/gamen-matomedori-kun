#ifndef RUNNER_NATIVE_WINDOW_H_
#define RUNNER_NATIVE_WINDOW_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>

// Flutterからは直接できない、窓とフォルダの操作（DSN-0097、DSN-0116）。
class NativeWindow {
 public:
  NativeWindow(flutter::BinaryMessenger* messenger, HWND window);

  // 最初の1枚が描けたときに、窓を出す。
  void Show();

 private:
  void Handle(const flutter::MethodCall<flutter::EncodableValue>& call,
              std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  // 操作バー: いつも手前に置き、撮影に写らないようにする。付けられたかを返す。
  bool ShowBar(int width, int height);
  // 大きな窓に戻す。初めて出すときは、前に閉じたときの窓 saved に合わせる。
  void ShowEditor(const flutter::EncodableMap& saved);
  // 前に閉じたときの窓を、今の画面に収まるように直して覚える。使えなければ、何もしない。
  void Recall(const flutter::EncodableMap& saved);
  // 今の大きな窓を覚える。
  void Remember();
  void ShowMaximized();
  // 次に開くときのために残す、大きな窓の位置、大きさ、最大化。
  flutter::EncodableValue Placement();

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  HWND window_;
  bool bar_ = false;
  RECT editor_{};  // 大きな窓の位置。空なら、まだない
  WINDOWPLACEMENT placement_{};  // 同じく、最大化しているかと、最大化を解いたときの位置
};

#endif  // RUNNER_NATIVE_WINDOW_H_
