#include "native_fullscreen.h"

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
  DestroyWindow(hwnd);
  UnregisterClassW(name, instance);
  return ok ? 0 : 3;
}
