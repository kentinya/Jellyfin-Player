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

bool CheckAnimatedResize(cinema::NativeFullscreen& full, HWND hwnd,
                         bool target, const RECT& expected,
                         bool prefer_compositor = false) {
  RECT initial{};
  if (!GetWindowRect(hwnd, &initial)) return false;
  bool done = false, succeeded = false, intermediate = false;
  full.AnimateFullscreen(
      hwnd, target,
      [&](bool ok) {
        done = true;
        succeeded = ok;
      },
      prefer_compositor);
  DWORD cloak = 0;
  const bool used_compositor =
      prefer_compositor && SUCCEEDED(DwmGetWindowAttribute(
                               hwnd, DWMWA_CLOAKED, &cloak, sizeof(cloak))) &&
      (cloak & DWM_CLOAKED_APP);
  RECT first_frame{};
  const bool starts_in_place = GetWindowRect(hwnd, &first_frame) &&
                               EqualRect(&initial, &first_frame);
  const auto until = GetTickCount64() + 3000;
  while (!done && GetTickCount64() < until) {
    MSG message{};
    if (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
      TranslateMessage(&message);
      DispatchMessageW(&message);
      RECT current{};
      if (!done && GetWindowRect(hwnd, &current) &&
          !EqualRect(&current, &initial) && !EqualRect(&current, &expected)) {
        intermediate = true;
      }
    } else {
      MsgWaitForMultipleObjects(0, nullptr, FALSE, 20, QS_ALLINPUT);
    }
  }
  // Ensure the callback cannot outlive the locals if the timer failed.
  if (!done) DestroyWindow(hwnd);
  bool released = true;
  if (used_compositor && IsWindow(hwnd)) {
    full.FinishPreview();
    cloak = 0;
    released = SUCCEEDED(DwmGetWindowAttribute(hwnd, DWMWA_CLOAKED, &cloak,
                                               sizeof(cloak))) &&
               !(cloak & DWM_CLOAKED_APP);
  }
  if (prefer_compositor) {
    std::cout << (used_compositor ? "Compositor preview used"
                                 : "Compositor unavailable; real HWND resized")
              << std::endl;
  }
  RECT final_bounds{};
  // With the preview the real HWND cannot move even to its destination until
  // completion. In the fallback it should still resize through real frames.
  return released && starts_in_place && done && succeeded &&
         intermediate != used_compositor &&
         GetWindowRect(hwnd, &final_bounds) &&
         EqualRect(&final_bounds, &expected) && full.IsFullscreen(hwnd) == target;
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
  MONITORINFO monitor{};
  monitor.cbSize = sizeof(MONITORINFO);
  if (!GetMonitorInfoW(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST),
                       &monitor)) {
    return 4;
  }
  if (!Check(CheckAnimatedResize(full, hwnd, true, monitor.rcMonitor),
             "animated entry did not grow through intermediate bounds") ||
      !Check(CheckAnimatedResize(full, hwnd, false, original),
             "animated exit did not shrink to the original bounds")) {
    if (IsWindow(hwnd)) DestroyWindow(hwnd);
    return 5;
  }
  ok &= Check(GetWindowLongPtrW(hwnd, GWL_STYLE) == original_style &&
                  (GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & WS_EX_TOPMOST) == 0,
              "animated exit did not restore frame styles and z-order");
  SetForegroundWindow(hwnd);
  if (!Check(CheckAnimatedResize(full, hwnd, true, monitor.rcMonitor, true),
             "composited entry did not preserve the actual window") ||
      !Check(CheckAnimatedResize(full, hwnd, false, original, true),
             "composited exit did not restore the actual window")) {
    if (IsWindow(hwnd)) DestroyWindow(hwnd);
    return 6;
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
