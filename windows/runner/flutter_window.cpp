#include "flutter_window.h"

#include <flutter/standard_method_codec.h>
#include <objbase.h>
#include <shellapi.h>
#include <shlobj.h>

#include <algorithm>
#include <cwctype>
#include <optional>
#include <string>

#include "flutter/generated_plugin_registrant.h"

namespace {

std::wstring NormalizeWinPath(const std::string& utf8) {
  if (utf8.empty()) return {};
  int n = MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()), nullptr, 0);
  if (n <= 0) return {};
  std::wstring p(static_cast<size_t>(n), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()), p.data(), n);
  std::replace(p.begin(), p.end(), L'/', L'\\');
  if (p.size() >= 8 && p.rfind(L"\\\\?\\", 0) == 0 &&
      std::towlower(p[4]) == L'u' && std::towlower(p[5]) == L'n' &&
      std::towlower(p[6]) == L'c' && p[7] == L'\\') {
    p = L"\\\\" + p.substr(8);
  } else if (p.rfind(L"\\\\?\\", 0) == 0) {
    p = p.substr(4);
  }
  while (p.size() > 3 && p.back() == L'\\') p.pop_back();
  return p;
}

bool ShellExec(const wchar_t* verb, const std::wstring& target) {
  return reinterpret_cast<INT_PTR>(
             ShellExecuteW(nullptr, verb, target.c_str(), nullptr, nullptr, SW_SHOWNORMAL)) > 32;
}

std::wstring ParentDirOf(const std::wstring& p) {
  size_t sep = p.find_last_of(L'\\');
  if (sep == std::wstring::npos) return {};
  if (sep == 2 && p[1] == L':') return p.substr(0, 3);
  if (p.rfind(L"\\\\", 0) == 0 && p.find(L'\\', 2) == sep) return p;  // Preserve UNC \\server\share
  return p.substr(0, sep);
}

bool RevealInExplorer(const std::wstring& path) {
  if (path.empty()) return false;
  const DWORD attrs = GetFileAttributesW(path.c_str());
  if (attrs == INVALID_FILE_ATTRIBUTES) {
    const auto parent = ParentDirOf(path);
    return !parent.empty() && ShellExec(L"explore", parent);
  }
  if (attrs & FILE_ATTRIBUTE_DIRECTORY) return ShellExec(L"explore", path);

  const auto parent = ParentDirOf(path);
  if (parent.empty()) return ShellExec(L"open", path);
  const HRESULT com_hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  PIDLIST_ABSOLUTE parent_pidl = ILCreateFromPathW(parent.c_str());
  PIDLIST_ABSOLUTE file_pidl = ILCreateFromPathW(path.c_str());
  bool ok = false;
  if (parent_pidl && file_pidl) {
    LPCITEMIDLIST items[1] = {file_pidl};
    ok = SUCCEEDED(SHOpenFolderAndSelectItems(parent_pidl, 1, items, 0));
  }
  if (file_pidl) ILFree(file_pidl);
  if (parent_pidl) ILFree(parent_pidl);
  if (com_hr == S_OK || com_hr == S_FALSE) CoUninitialize();
  return ok || ShellExec(L"explore", parent);
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project) : project_(project) {}
FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) return false;
  RECT frame = GetClientArea();
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  if (!flutter_controller_->engine() || !flutter_controller_->view()) return false;

  RegisterPlugins(flutter_controller_->engine());
  RegisterSystemFilesChannel();
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  flutter_controller_->engine()->SetNextFrameCallback([&]() { this->Show(); });
  flutter_controller_->ForceRedraw();
  return true;
}

void FlutterWindow::RegisterSystemFilesChannel() {
  system_files_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "com.animeget/system_files",
      &flutter::StandardMethodCodec::GetInstance());
  system_files_channel_->SetMethodCallHandler([](const auto& call, auto result) {
    const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
    auto it = args ? args->find(flutter::EncodableValue("path")) : args->end();
    const auto* raw = (args && it != args->end()) ? std::get_if<std::string>(&it->second) : nullptr;
    if (!raw || raw->empty()) {
      result->Success(flutter::EncodableValue(false));
      return;
    }
    const auto path = NormalizeWinPath(*raw);
    if (call.method_name() == "openFile") {
      result->Success(flutter::EncodableValue(ShellExec(L"open", path)));
    } else if (call.method_name() == "showInFolder") {
      result->Success(flutter::EncodableValue(RevealInExplorer(path)));
    } else {
      result->NotImplemented();
    }
  });
}

void FlutterWindow::OnDestroy() {
  system_files_channel_ = nullptr;
  flutter_controller_ = nullptr;
  Win32Window::OnDestroy();
}

LRESULT FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                                      WPARAM const wparam, LPARAM const lparam) noexcept {
  if (flutter_controller_) {
    if (auto res = flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam, lparam)) {
      return *res;
    }
  }
  if (message == WM_FONTCHANGE) flutter_controller_->engine()->ReloadSystemFonts();
  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
