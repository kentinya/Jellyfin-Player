#include "native_fullscreen.h"
#include "native_tray.h"

#include <iostream>

namespace {
LRESULT CALLBACK FramelessProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
  // Model the existing window_manager frameless client area without using its
  // defective fullscreen state machine. Production keeps that flag unchanged.
  if (msg == WM_NCCALCSIZE && wp) return 0;
  return DefWindowProcW(hwnd, msg, wp, lp);
}

bool Check(bool condition, const char* message) {
  if (!condition) std::cerr << message << std::endl;
  return condition;
}
bool permit_tray = false;
UINT callback_message = 0;
int removals = 0;
BOOL WINAPI FakeShellNotify(DWORD action, PNOTIFYICONDATAW data) {
  if (action == NIM_ADD) {
    callback_message = data->uCallbackMessage;
    return permit_tray ? TRUE : FALSE;
  }
  if (action == NIM_DELETE) ++removals;
  return TRUE;
}
}  // namespace

int main() {
  const wchar_t* name = L"CinemaNativeFullscreenSmoke";
  HINSTANCE instance = GetModuleHandleW(nullptr);
  WNDCLASSW wc{};
  wc.lpfnWndProc = FramelessProc;
  wc.hInstance = instance;
  wc.lpszClassName = name;
  if (!RegisterClassW(&wc)) return 1;
  HWND hwnd = CreateWindowExW(0, name, L"Cinema smoke", WS_OVERLAPPEDWINDOW,
                              80, 80, 640, 480, nullptr, nullptr, instance,
                              nullptr);
  if (!hwnd) return 2;
  ShowWindow(hwnd, SW_SHOWNOACTIVATE);
  cinema::NativeFullscreen full;
  RECT original{};
  GetWindowRect(hwnd, &original);
  const auto original_style = GetWindowLongPtrW(hwnd, GWL_STYLE);
  bool ok = true;
  for (int i = 0; i < 2; ++i) {
    ok &= Check(full.SetFullscreen(hwnd, true), "first/second native entry failed");
    ok &= Check(full.IsFullscreen(hwnd), "client and outer rect do not fill monitor");
    ok &= Check(full.SetForeground(hwnd, false), "blur failed");
    ok &= Check((GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & WS_EX_TOPMOST) == 0,
                "blur did not release topmost");
    ok &= Check(full.SetForeground(hwnd, true), "focus failed");
    ok &= Check(full.SetFullscreen(hwnd, false), "native exit failed");
    RECT restored{};
    GetWindowRect(hwnd, &restored);
    ok &= Check(EqualRect(&original, &restored), "normal bounds not restored");
    ok &= Check(GetWindowLongPtrW(hwnd, GWL_STYLE) == original_style,
                "original window style not restored");
    ok &= Check(!full.IsFullscreen(hwnd), "exit still reported fullscreen");
  }
  ShowWindow(hwnd, SW_MAXIMIZE);
  ok &= Check(IsZoomed(hwnd) != FALSE, "maximize setup failed");
  ok &= Check(full.SetFullscreen(hwnd, true) && full.IsFullscreen(hwnd),
              "maximized fullscreen entry failed");
  ok &= Check(full.SetFullscreen(hwnd, false) && IsZoomed(hwnd),
              "maximized state not restored");
  ShowWindow(hwnd, SW_RESTORE);
  RECT restored_normal{};
  GetWindowRect(hwnd, &restored_normal);
  ok &= Check(EqualRect(&original, &restored_normal), "restore rectangle lost");
  {
    cinema::NativeTray tray(FakeShellNotify);
    ok &= Check(!tray.Hide(hwnd, []() {}) && IsWindowVisible(hwnd),
                "tray failure hid the window");
    permit_tray = true;
    ShowWindow(hwnd, SW_MAXIMIZE);
    ok &= Check(tray.Hide(hwnd, []() {}) && !IsWindowVisible(hwnd),
                "tray did not hide the window");
    SendMessageW(hwnd, callback_message, 1, WM_LBUTTONUP);
    ok &= Check(IsWindowVisible(hwnd) && IsZoomed(hwnd) && removals == 1,
                "tray click did not restore maximized window");
    ok &= Check(tray.Hide(hwnd, []() {}), "second tray hide failed");
    permit_tray = false;
    SendMessageW(hwnd, RegisterWindowMessageW(L"TaskbarCreated"), 0, 0);
    ok &= Check(IsWindowVisible(hwnd),
                "failed Explorer re-registration left window hidden");
    permit_tray = true;
    ok &= Check(tray.Hide(hwnd, []() {}), "third tray hide failed");
    tray.Detach();
    ok &= Check(removals == 2, "tray detach did not remove icon");
  }
  DestroyWindow(hwnd);
  UnregisterClassW(name, instance);
  return ok ? 0 : 3;
}
