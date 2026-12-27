#include "native_fullscreen.h"
#include "native_tray.h"

#include <iostream>

namespace {
HWND video_window = nullptr;
cinema::NativeFullscreen* probing_fullscreen = nullptr;
int resize_messages = 0;
bool nested_resize = false;
bool erased_video = false;

LRESULT CALLBACK FramelessProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
  // Model the existing window_manager frameless client area without using its
  // defective fullscreen state machine. Production keeps that flag unchanged.
  if (msg == WM_NCCALCSIZE) return 0;
  if (msg == WM_SIZE && probing_fullscreen) {
    ++resize_messages;
    if (video_window &&
        SendMessageW(video_window, WM_ERASEBKGND, 0, 0) != 1) {
      erased_video = true;
    }
    // Model Flutter pumping a window request from inside a platform resize.
    auto* full = probing_fullscreen;
    probing_fullscreen = nullptr;
    nested_resize |= full->SetFullscreen(hwnd, !full->IsFullscreen(hwnd));
    probing_fullscreen = full;
  }
  return DefWindowProcW(hwnd, msg, wp, lp);
}

bool Check(bool condition, const char* message) {
  if (!condition) std::cerr << message << std::endl;
  return condition;
}

bool CheckDirectResize(cinema::NativeFullscreen& full, HWND hwnd,
                       bool target, const RECT& expected) {
  const auto style = GetWindowLongPtrW(hwnd, GWL_STYLE);
  resize_messages = 0;
  nested_resize = erased_video = false;
  probing_fullscreen = &full;
  const bool succeeded = full.SetFullscreen(hwnd, target);
  probing_fullscreen = nullptr;
  RECT bounds{}, video{};
  return Check(succeeded && GetWindowRect(hwnd, &bounds) &&
                   EqualRect(&bounds, &expected) &&
                   full.IsFullscreen(hwnd) == target,
               "fullscreen call did not commit the requested bounds") &&
         Check(resize_messages == 1, "fullscreen produced extra resize frames") &&
         Check(GetWindowLongPtrW(hwnd, GWL_STYLE) == style,
               "live frame style changed") &&
         Check(!nested_resize, "fullscreen resize reentered") &&
         Check(!video_window ||
                   (GetWindowRect(video_window, &video) && EqualRect(&bounds, &video)),
               "HDR surface did not follow the owner") &&
         Check(!erased_video, "HDR background erase was not intercepted");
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
  HWND hwnd = CreateWindowExW(WS_EX_WINDOWEDGE | WS_EX_CLIENTEDGE, name,
                              L"Cinema smoke", WS_OVERLAPPEDWINDOW, 80, 80,
                              640, 480, nullptr, nullptr, instance, nullptr);
  if (!hwnd) return 2;
  // Mirror window_manager.setAsFrameless(): force a frame calculation after
  // creation so the synthetic client already spans the whole window.
  if (!SetWindowPos(hwnd, nullptr, 0, 0, 0, 0,
                    SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE |
                        SWP_FRAMECHANGED)) {
    return 2;
  }
  cinema::NativeFullscreen::ConfigureFramelessBorder(hwnd);
  ShowWindow(hwnd, SW_SHOWNOACTIVATE);
  cinema::NativeFullscreen full;
  RECT original{}, client{};
  POINT client_origin{};
  GetWindowRect(hwnd, &original);
  const auto original_style = GetWindowLongPtrW(hwnd, GWL_STYLE);
  const auto original_ex_style = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
  bool ok = true;
  ok &= Check((original_style & WS_CAPTION) == 0 &&
                  (original_ex_style & (WS_EX_CLIENTEDGE | WS_EX_STATICEDGE |
                                        WS_EX_DLGMODALFRAME)) == 0,
              "frameless window retained a native caption or explicit edge");
  // WS_EX_WINDOWEDGE can be set by Windows for WS_THICKFRAME. Assert the
  // client geometry and effective non-client rendering, not that derived bit.
  const bool has_client =
      GetClientRect(hwnd, &client) && ClientToScreen(hwnd, &client_origin);
  OffsetRect(&client, client_origin.x, client_origin.y);
  ok &= Check(has_client && EqualRect(&client, &original),
              "frameless client did not cover the outer rectangle");
  BOOL non_client_rendering = TRUE;
  ok &= Check(SUCCEEDED(DwmGetWindowAttribute(
                  hwnd, DWMWA_NCRENDERING_ENABLED, &non_client_rendering,
                  sizeof(non_client_rendering))) && !non_client_rendering,
              "DWM is still rendering the non-client frame");
  constexpr LONG_PTR window_controls =
      WS_THICKFRAME | WS_MAXIMIZEBOX | WS_MINIMIZEBOX | WS_SYSMENU;
  ok &= Check((original_style & window_controls) == window_controls,
              "frameless setup removed resize or window controls");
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
  if (!Check(CheckDirectResize(full, hwnd, true, monitor.rcMonitor),
             "direct entry failed") ||
      !Check(CheckDirectResize(full, hwnd, false, original),
             "direct exit failed")) {
    if (IsWindow(hwnd)) DestroyWindow(hwnd);
    return 5;
  }
  ok &= Check(GetWindowLongPtrW(hwnd, GWL_STYLE) == original_style &&
                  (GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & WS_EX_TOPMOST) == 0,
              "direct exit did not restore frame styles and z-order");
  const wchar_t* video_name = L"MEDIA_KIT_HDR_HOST_WINDOW";
  WNDCLASSW video_class{};
  video_class.lpfnWndProc = DefWindowProcW;
  video_class.hInstance = instance;
  video_class.lpszClassName = video_name;
  if (!RegisterClassW(&video_class)) return 6;
  video_window = CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
      video_name, L"", WS_POPUP, original.left, original.top,
      original.right - original.left, original.bottom - original.top,
      nullptr, nullptr, instance, nullptr);
  if (!video_window ||
      !SetWindowPos(video_window, hwnd, original.left, original.top,
                    original.right - original.left,
                    original.bottom - original.top,
                    SWP_NOACTIVATE | SWP_NOSENDCHANGING | SWP_SHOWWINDOW) ||
      GetWindow(hwnd, GW_HWNDNEXT) != video_window) {
    return 6;
  }
  if (!Check(CheckDirectResize(full, hwnd, true, monitor.rcMonitor),
             "live HDR fullscreen entry failed")) {
    return 6;
  }
  // The actual media plugin follows the owner's topmost band while resizing.
  // Mirror the same placement here before testing the direct exit.
  SetWindowPos(video_window, hwnd, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
  if (!Check(CheckDirectResize(full, hwnd, false, original),
             "live HDR fullscreen exit failed")) {
    return 6;
  }
  DestroyWindow(video_window);
  video_window = nullptr;
  UnregisterClassW(video_name, instance);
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
