#ifndef JELLYFIN_CINEMA_NATIVE_TRAY_H_
#define JELLYFIN_CINEMA_NATIVE_TRAY_H_

#include <windows.h>
#include <commctrl.h>
#include <shellapi.h>
#include <strsafe.h>

#include <functional>
#include <utility>

namespace cinema {

// Owns the notification icon, not the engine or the Flutter window lifecycle.
class NativeTray {
 public:
  using NotifyFn = decltype(&Shell_NotifyIconW);
  explicit NativeTray(NotifyFn notify = Shell_NotifyIconW) : notify_(notify) {}
  ~NativeTray() { Detach(); }
  NativeTray(const NativeTray&) = delete;
  NativeTray& operator=(const NativeTray&) = delete;

  bool Hide(HWND hwnd, std::function<void()> exit) {
    if (!hwnd || !IsWindow(hwnd)) return false;
    if (hwnd_ && hwnd_ != hwnd) Detach();
    if (!hwnd_) {
      if (!SetWindowSubclass(hwnd, &SubclassProc, kSubclass,
                             reinterpret_cast<DWORD_PTR>(this))) {
        return false;
      }
      hwnd_ = hwnd;
      taskbar_created_ = RegisterWindowMessageW(L"TaskbarCreated");
    }
    if (!registered_ && !AddIcon()) {
      Detach();
      return false;  // Never hide a window without a way to restore it.
    }
    exit_ = std::move(exit);
    ShowWindow(hwnd_, SW_HIDE);
    if (IsWindowVisible(hwnd_)) {
      Detach();
      return false;
    }
    return true;
  }

  void Restore() {
    if (!hwnd_) return;
    if (IsIconic(hwnd_)) ShowWindow(hwnd_, SW_RESTORE);
    else ShowWindow(hwnd_, SW_SHOW);
    SetForegroundWindow(hwnd_);
    RemoveIcon();
  }

  void Detach() {
    if (!hwnd_) return;
    RemoveIcon();
    RemoveWindowSubclass(hwnd_, &SubclassProc, kSubclass);
    hwnd_ = nullptr;
    exit_ = {};
  }

 private:
  static constexpr UINT kTrayMessage = WM_APP + 0x426;
  static constexpr UINT kId = 1;
  static constexpr UINT_PTR kSubclass = 0x43494E54;
  static constexpr UINT kShow = 1;
  static constexpr UINT kExit = 2;

  NOTIFYICONDATAW IconData() const {
    NOTIFYICONDATAW data{};
    data.cbSize = sizeof(data);
    data.hWnd = hwnd_;
    data.uID = kId;
    return data;
  }

  bool AddIcon() {
    auto data = IconData();
    data.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
    data.uCallbackMessage = kTrayMessage;
    data.hIcon = reinterpret_cast<HICON>(
        GetClassLongPtrW(hwnd_, GCLP_HICONSM));
    if (!data.hIcon) {
      data.hIcon = reinterpret_cast<HICON>(GetClassLongPtrW(hwnd_, GCLP_HICON));
    }
    if (!data.hIcon) {
      data.hIcon = LoadIconW(nullptr, MAKEINTRESOURCEW(32512));
    }
    StringCchCopyW(data.szTip, ARRAYSIZE(data.szTip), L"Jellyfin Cinema");
    registered_ = notify_(NIM_ADD, &data) != FALSE;
    // Use legacy mouse notifications; the callback decodes that format.
    return registered_;
  }

  void RemoveIcon() {
    if (!registered_) return;
    auto data = IconData();
    notify_(NIM_DELETE, &data);
    registered_ = false;
  }

  void ContextMenu() {
    POINT point{};
    if (!GetCursorPos(&point)) return;
    HMENU menu = CreatePopupMenu();
    if (!menu) return;
    if (!AppendMenuW(menu, MF_STRING, kShow, L"\u663e\u793a\u7a97\u53e3") ||
        !AppendMenuW(menu, MF_STRING, kExit, L"\u9000\u51fa")) {
      DestroyMenu(menu);
      return;
    }
    SetForegroundWindow(hwnd_);
    const UINT command = static_cast<UINT>(TrackPopupMenu(
        menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON, point.x, point.y,
        0, hwnd_, nullptr));
    DestroyMenu(menu);
    PostMessageW(hwnd_, WM_NULL, 0, 0);
    if (command == kShow) Restore();
    else if (command == kExit && exit_) exit_();
  }

  static LRESULT CALLBACK SubclassProc(HWND hwnd, UINT message, WPARAM wparam,
                                       LPARAM lparam, UINT_PTR,
                                       DWORD_PTR data) {
    auto* self = reinterpret_cast<NativeTray*>(data);
    if (message == WM_NCDESTROY) {
      self->Detach();
    } else if (message == self->taskbar_created_ && message != 0 &&
               self->registered_) {
      self->registered_ = false;
      if (!self->AddIcon()) self->Restore();  // Explorer restart.
    } else if (message == kTrayMessage && wparam == kId && self->registered_) {
      if (lparam == WM_LBUTTONUP) self->Restore();
      else if (lparam == WM_RBUTTONUP) self->ContextMenu();
      return 0;
    }
    return DefSubclassProc(hwnd, message, wparam, lparam);
  }

  NotifyFn notify_;
  HWND hwnd_ = nullptr;
  UINT taskbar_created_ = 0;
  bool registered_ = false;
  std::function<void()> exit_;
};

}  // namespace cinema

#endif  // JELLYFIN_CINEMA_NATIVE_TRAY_H_
