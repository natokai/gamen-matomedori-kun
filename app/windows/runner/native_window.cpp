#include "native_window.h"

#include <dwmapi.h>
#include <flutter/standard_method_codec.h>
#include <shellapi.h>
#include <shobjidl.h>
#include <wrl/client.h>

#include <algorithm>
#include <filesystem>
#include <optional>
#include <string>
#include <variant>

#include "utils.h"

namespace {

using flutter::EncodableMap;
using flutter::EncodableValue;
using Microsoft::WRL::ComPtr;

int IntOf(const EncodableMap& map, const char* key) {
  const auto found = map.find(EncodableValue(key));
  if (found == map.end() || !std::holds_alternative<int32_t>(found->second)) {
    return 0;
  }
  return std::get<int32_t>(found->second);
}

std::wstring Wide(const std::string& text) {
  const int size = ::MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.data(),
                                         static_cast<int>(text.size()), nullptr, 0);
  std::wstring wide(size, L'\0');
  ::MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.data(),
                        static_cast<int>(text.size()), wide.data(), size);
  return wide;
}

// 画面のうち、タスクバーを除いた場所。
RECT WorkArea(HMONITOR monitor) {
  MONITORINFO info{sizeof(MONITORINFO)};
  ::GetMonitorInfoW(monitor, &info);
  return info.rcWork;
}

RECT WorkArea(HWND window) {
  return WorkArea(::MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST));
}

// フォルダを1つ選ぶ。やめたときは空、失敗したときは HRESULT を返す。
HRESULT PickFolder(HWND owner, std::optional<std::string>* path) {
  ComPtr<IFileOpenDialog> dialog;
  HRESULT hr = ::CoCreateInstance(CLSID_FileOpenDialog, nullptr, CLSCTX_INPROC_SERVER,
                                  IID_PPV_ARGS(&dialog));
  if (FAILED(hr)) return hr;
  FILEOPENDIALOGOPTIONS options = 0;
  hr = dialog->GetOptions(&options);
  if (FAILED(hr)) return hr;
  hr = dialog->SetOptions(options | FOS_PICKFOLDERS | FOS_FORCEFILESYSTEM);
  if (FAILED(hr)) return hr;
  hr = dialog->Show(owner);
  if (hr == HRESULT_FROM_WIN32(ERROR_CANCELLED)) return S_OK;
  if (FAILED(hr)) return hr;
  ComPtr<IShellItem> item;
  hr = dialog->GetResult(&item);
  if (FAILED(hr)) return hr;
  PWSTR name = nullptr;
  hr = item->GetDisplayName(SIGDN_FILESYSPATH, &name);
  if (FAILED(hr)) return hr;
  *path = Utf8FromUtf16(name);
  ::CoTaskMemFree(name);
  return S_OK;
}

bool OpenFolder(HWND owner, const std::string& path) {
  const std::wstring wide = Wide(path);
  const DWORD attributes = ::GetFileAttributesW(wide.c_str());
  if (attributes == INVALID_FILE_ATTRIBUTES ||
      (attributes & FILE_ATTRIBUTE_DIRECTORY) == 0) {
    return false;
  }
  return reinterpret_cast<INT_PTR>(::ShellExecuteW(owner, L"explore", wide.c_str(), nullptr,
                                                   nullptr, SW_SHOWNORMAL)) > 32;
}

// 書き出しのフォルダにある、アプリが付けた名前のPDFだけを、PCで決めてあるアプリで開く。
bool OpenPdf(HWND owner, const std::string& path) {
  const std::filesystem::path file(Wide(path));
  std::error_code error;
  if (file.extension() != L".pdf" || file.stem() != file.parent_path().filename() ||
      !std::filesystem::is_regular_file(file, error)) {
    return false;
  }
  return reinterpret_cast<INT_PTR>(::ShellExecuteW(owner, L"open", file.c_str(), nullptr, nullptr,
                                                   SW_SHOWNORMAL)) > 32;
}

}  // namespace

NativeWindow::NativeWindow(flutter::BinaryMessenger* messenger, HWND window)
    : channel_(std::make_unique<flutter::MethodChannel<EncodableValue>>(
          messenger, "binder/native", &flutter::StandardMethodCodec::GetInstance())),
      window_(window) {
  channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) { Handle(call, std::move(result)); });
}

void NativeWindow::Handle(
    const flutter::MethodCall<EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
  const std::string& method = call.method_name();
  const auto* map = std::get_if<EncodableMap>(call.arguments());
  const auto* text = std::get_if<std::string>(call.arguments());
  if (method == "allow" && call.arguments() != nullptr) {
    const auto pid = static_cast<DWORD>(call.arguments()->LongValue());
    result->Success(EncodableValue(::AllowSetForegroundWindow(pid) != 0));
  } else if (method == "bar" && map != nullptr) {
    result->Success(EncodableValue(ShowBar(IntOf(*map, "width"), IntOf(*map, "height"))));
  } else if (method == "editor") {
    ShowEditor(map != nullptr ? *map : EncodableMap());
    result->Success();
  } else if (method == "placement") {
    result->Success(Placement());
  } else if (method == "front") {
    result->Success(EncodableValue(::SetForegroundWindow(window_) != 0));
  } else if (method == "pickFolder") {
    std::optional<std::string> path;
    const HRESULT hr = PickFolder(window_, &path);
    if (FAILED(hr)) {
      result->Error("pick_folder", std::to_string(hr));
    } else {
      result->Success(path ? EncodableValue(*path) : EncodableValue());
    }
  } else if (method == "darkFrame" && call.arguments() != nullptr &&
             std::holds_alternative<bool>(*call.arguments())) {
    const BOOL dark = std::get<bool>(*call.arguments());
    ::DwmSetWindowAttribute(window_, DWMWA_USE_IMMERSIVE_DARK_MODE, &dark, sizeof(dark));
    result->Success();
  } else if (method == "openPdf" && text != nullptr) {
    result->Success(EncodableValue(OpenPdf(window_, *text)));
  } else if (method == "openFolder" && text != nullptr) {
    result->Success(EncodableValue(OpenFolder(window_, *text)));
  } else {
    result->NotImplemented();
  }
}

bool NativeWindow::ShowBar(int width, int height) {
  const double scale = ::GetDpiForWindow(window_) / 96.0;
  const RECT area = WorkArea(window_);
  if (!bar_) {
    Remember();
  }
  // 最大化は、先に解かず、印だけを外す。解くと、大きな窓に一度戻ってから縮むのが見える。
  const LONG style = ::GetWindowLongW(window_, GWL_STYLE) &
                     ~(WS_THICKFRAME | WS_MAXIMIZEBOX | WS_MAXIMIZE);
  ::SetWindowLongW(window_, GWL_STYLE, style);
  RECT size{0, 0, static_cast<LONG>(width * scale), static_cast<LONG>(height * scale)};
  ::AdjustWindowRectExForDpi(&size, style, FALSE, 0, ::GetDpiForWindow(window_));
  const int w = std::min(size.right - size.left, area.right - area.left);
  const int h = std::min(size.bottom - size.top, area.bottom - area.top);
  RECT now{};
  ::GetWindowRect(window_, &now);
  int x = bar_ ? now.left : area.left + (area.right - area.left - w) / 2;
  int y = bar_ ? now.top : area.top + static_cast<int>(8 * scale);
  // 知らせで背が伸びても、画面の下にはみ出さない。
  y = std::max<int>(area.top, std::min<int>(y, area.bottom - h));
  bar_ = true;
  ::SetWindowPos(window_, HWND_TOPMOST, x, y, w, h, SWP_NOACTIVATE | SWP_FRAMECHANGED);
  return ::SetWindowDisplayAffinity(window_, WDA_EXCLUDEFROMCAPTURE) != 0;
}

void NativeWindow::ShowEditor(const EncodableMap& saved) {
  bar_ = false;
  ::SetWindowDisplayAffinity(window_, WDA_NONE);
  if (::IsRectEmpty(&editor_)) {
    Recall(saved);
  }
  // 初めて使うときと、前の場所の画面が外れているときは、今の画面の8割の大きさで、真ん中に出す。
  if (::IsRectEmpty(&editor_) || ::MonitorFromRect(&editor_, MONITOR_DEFAULTTONULL) == nullptr) {
    const RECT area = WorkArea(window_);
    editor_ = area;
    ::InflateRect(&editor_, -(area.right - area.left) / 10, -(area.bottom - area.top) / 10);
    placement_.showCmd = SW_SHOWNORMAL;
  }
  const bool maximized = placement_.showCmd == SW_SHOWMAXIMIZED;
  ::SetWindowLongW(window_, GWL_STYLE,
                   ::GetWindowLongW(window_, GWL_STYLE) | WS_THICKFRAME | WS_MAXIMIZEBOX |
                       (maximized ? WS_MAXIMIZE : 0));
  const auto move = [this] {
    ::SetWindowPos(window_, HWND_NOTOPMOST, editor_.left, editor_.top, editor_.right - editor_.left,
                   editor_.bottom - editor_.top, SWP_FRAMECHANGED);
  };
  move();
  RECT now{};
  ::GetWindowRect(window_, &now);
  if (!::EqualRect(&now, &editor_)) {
    move();  // 拡大率の違う画面に移ると、Windowsが大きさを変えるため、もう一度合わせる
  }
  if (maximized && ::IsWindowVisible(window_)) {
    ShowMaximized();
  }
}

void NativeWindow::Show() {
  if (placement_.showCmd == SW_SHOWMAXIMIZED) {
    ShowMaximized();
  } else {
    ::ShowWindow(window_, SW_SHOWNORMAL);
  }
}

// 大きさは、もう変えてある。最大化を解いたときの位置を、Windowsに伝える。
void NativeWindow::ShowMaximized() {
  placement_.flags = 0;
  ::SetWindowPlacement(window_, &placement_);
}

void NativeWindow::Recall(const EncodableMap& saved) {
  // 設定のファイルから読んだままの値なので、計算であふれない範囲に収める。
  const auto number = [&saved](const char* key) {
    return std::clamp(IntOf(saved, key), -100000, 100000);
  };
  int width = number("width");
  int height = number("height");
  if (width <= 0 || height <= 0) {
    return;
  }
  RECT normal{number("left"), number("top"), 0, 0};
  normal.right = normal.left + width;
  normal.bottom = normal.top + height;
  const HMONITOR monitor = ::MonitorFromRect(&normal, MONITOR_DEFAULTTONULL);
  if (monitor == nullptr) {
    return;
  }
  // 窓の左右と下には、見えない縁がある。画面の端に付けた窓は、縁の分だけ外に出ている。
  const UINT dpi = ::GetDpiForWindow(window_);
  const int edge = ::GetSystemMetricsForDpi(SM_CXSIZEFRAME, dpi) +
                   ::GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
  const RECT area = WorkArea(monitor);
  width = std::min<int>(width, area.right - area.left + 2 * edge);
  height = std::min<int>(height, area.bottom - area.top + edge);
  normal.left = std::clamp<LONG>(normal.left, area.left - edge, area.right + edge - width);
  normal.top = std::clamp<LONG>(normal.top, area.top, area.bottom + edge - height);
  normal.right = normal.left + width;
  normal.bottom = normal.top + height;

  const auto found = saved.find(EncodableValue("maximized"));
  const bool* maximized = found == saved.end() ? nullptr : std::get_if<bool>(&found->second);
  placement_.length = sizeof(placement_);
  placement_.rcNormalPosition = normal;
  editor_ = normal;
  placement_.showCmd = SW_SHOWNORMAL;
  if (maximized != nullptr && *maximized) {
    placement_.showCmd = SW_SHOWMAXIMIZED;
    editor_ = area;
    ::InflateRect(&editor_, edge, edge);
  }
}

void NativeWindow::Remember() {
  ::GetWindowRect(window_, &editor_);
  placement_.length = sizeof(placement_);
  ::GetWindowPlacement(window_, &placement_);
}

EncodableValue NativeWindow::Placement() {
  if (!bar_) {
    Remember();
  }
  const bool maximized =
      placement_.showCmd == SW_SHOWMAXIMIZED ||
      (placement_.showCmd == SW_SHOWMINIMIZED && (placement_.flags & WPF_RESTORETOMAXIMIZED) != 0);
  // 最大化か最小化のときは、解いたときの位置を残す。
  const RECT& at = placement_.showCmd == SW_SHOWNORMAL ? editor_ : placement_.rcNormalPosition;
  return EncodableValue(EncodableMap{
      {EncodableValue("left"), EncodableValue(static_cast<int32_t>(at.left))},
      {EncodableValue("top"), EncodableValue(static_cast<int32_t>(at.top))},
      {EncodableValue("width"), EncodableValue(static_cast<int32_t>(at.right - at.left))},
      {EncodableValue("height"), EncodableValue(static_cast<int32_t>(at.bottom - at.top))},
      {EncodableValue("maximized"), EncodableValue(maximized)},
  });
}
