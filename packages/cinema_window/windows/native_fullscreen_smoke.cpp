#include "native_fullscreen.h"
#include "native_tray.h"

#include <iostream>

namespace {
HWND video_window = nullptr;
int resize_messages = 0;
bool nested_resize = false;
bool mismatched_surfaces = false;
bool erased_video = false;
bool probing = false;
constexpr UINT_PTR kFullscreenTimer = 0x4A4646;

LRESULT CALLBACK FramelessProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
  // Model the existing window_manager frameless client area without using its
  // defective fullscreen state machine. Production keeps that flag unchanged.
  if (msg == WM_NCCALCSIZE) return 0;
  if (msg == WM_SIZE && probing) {
    ++resize_messages;
    if (video_window &&
        SendMessageW(video_window, WM_ERASEBKGND, 0, 0) != 1) {
      erased_video = true;
    }
    // Model Flutter pumping messages from inside a platform resize.
    const int before = resize_messages;
    Sleep(16);
    SendMessageW(hwnd, WM_TIMER, kFullscreenTimer, 0);
    nested_resize |= before != resize_messages;
  }
  return DefWindowProcW(hwnd, msg, wp, lp);
}

bool Check(bool condition, const char* message) {
  if (!condition) std::cerr << message << std::endl;
  return condition;
}

bool CheckAnimatedResize(cinema::NativeFullscreen& full, HWND hwnd,
                         bool target, const RECT& expected) {
  RECT initial{};
  if (!GetWindowRect(hwnd, &initial)) return false;
  const auto style = GetWindowLongPtrW(hwnd, GWL_STYLE);
  bool done = false, succeeded = false, intermediate = false;
  bool style_changed = false, cloaked = false;
  resize_messages = 0;
  mismatched_surfaces = erased_video = false;
  probing = true;
  full.AnimateFullscreen(hwnd, target, [&](bool ok) {
    done = true;
    succeeded = ok;
  });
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
      if (video_window) {
        RECT video{};
        if (!GetWindowRect(hwnd, &current) ||
            !GetWindowRect(video_window, &video) ||
            !EqualRect(&current, &video)) {
          if (!mismatched_surfaces) {
            std::cerr << "HDR bounds differ: window " << current.left << ','
                      << current.top << ',' << current.right << ',' << current.bottom
                      << ", host " << video.left << ',' << video.top << ','
                      << video.right << ',' << video.bottom << std::endl;
          }
          mismatched_surfaces = true;
        }
      }
      style_changed |= GetWindowLongPtrW(hwnd, GWL_STYLE) != style;
      DWORD cloak = 0;
      if (SUCCEEDED(DwmGetWindowAttribute(hwnd, DWMWA_CLOAKED, &cloak,
                                          sizeof(cloak)))) {
        cloaked |= (cloak & DWM_CLOAKED_APP) != 0;
      }
    } else {
      MsgWaitForMultipleObjects(0, nullptr, FALSE, 20, QS_ALLINPUT);
    }
  }
  probing = false;
  // Ensure the callback cannot outlive the locals if the timer failed.
  if (!done) DestroyWindow(hwnd);
  RECT final_bounds{};
  return Check(starts_in_place && intermediate && resize_messages > 1,
               "animation skipped the real intermediate bounds") &&
         Check(!cloaked && !style_changed, "live frame was hidden or rebuilt") &&
         Check(!nested_resize, "resize reentered on a nested timer message") &&
         Check(!mismatched_surfaces, "HDR host was out of sync") &&
         Check(!erased_video, "HDR background erase was not intercepted") &&
         done && succeeded && GetWindowRect(hwnd, &final_bounds) &&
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
  // Mirror window_manager.setAsFrameless(): force a frame calculation after
  // creation so the synthetic client already spans the whole window.
  if (!SetWindowPos(hwnd, nullptr, 0, 0, 0, 0,
                    SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE |
                        SWP_FRAMECHANGED)) {
    return 2;
  }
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
  if (!Check(CheckAnimatedResize(full, hwnd, true, monitor.rcMonitor),
             "live HDR fullscreen entry failed")) {
    return 6;
  }
  // The actual media plugin follows the owner's topmost band while resizing.
  // Mirror the same placement here before testing the animated exit.
  SetWindowPos(video_window, hwnd, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
  if (!Check(CheckAnimatedResize(full, hwnd, false, original),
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
