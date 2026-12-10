#ifndef CINEMA_NATIVE_FULLSCREEN_H_
#define CINEMA_NATIVE_FULLSCREEN_H_

#include <windows.h>

namespace cinema {

// All operations must run on the HWND owner thread. No global window lookup,
// no display-mode changes and no manipulation of the taskbar itself.
class NativeFullscreen {
 public:
  bool active() const { return active_; }

  bool IsFullscreen(HWND hwnd) const {
    if (!active_ || hwnd != hwnd_ || !IsWindow(hwnd) || IsZoomed(hwnd) ||
        (GetWindowLongPtrW(hwnd, GWL_STYLE) & WS_CAPTION) != 0) {
      return false;
    }
    MONITORINFO monitor{};
    monitor.cbSize = sizeof(MONITORINFO);
    RECT outer{}, client{};
    if (!GetMonitorInfoW(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST),
                         &monitor) ||
        !GetWindowRect(hwnd, &outer) || !GetClientRect(hwnd, &client)) {
      return false;
    }
    POINT origin{client.left, client.top};
    POINT end{client.right, client.bottom};
    if (!ClientToScreen(hwnd, &origin) || !ClientToScreen(hwnd, &end)) {
      return false;
    }
    const RECT screen_client{origin.x, origin.y, end.x, end.y};
    return EqualRect(&outer, &monitor.rcMonitor) &&
           EqualRect(&screen_client, &monitor.rcMonitor);
  }

  bool SetFullscreen(HWND hwnd, bool target) {
    if (!IsWindow(hwnd)) return false;
    if (!target) return Restore(hwnd);
    if (active_) return IsFullscreen(hwnd);

    MONITORINFO monitor{};
    monitor.cbSize = sizeof(MONITORINFO);
    WINDOWPLACEMENT placement{};
    placement.length = sizeof(WINDOWPLACEMENT);
    if (!GetMonitorInfoW(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST),
                         &monitor) ||
        !GetWindowPlacement(hwnd, &placement)) {
      return false;
    }

    hwnd_ = hwnd;
    placement_ = placement;
    style_ = GetWindowLongPtrW(hwnd, GWL_STYLE);
    ex_style_ = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
    was_topmost_ = (ex_style_ & WS_EX_TOPMOST) != 0;
    active_ = true;  // Retain the snapshot even if a partial transition fails.

    if (IsZoomed(hwnd) || IsIconic(hwnd)) ShowWindow(hwnd, SW_RESTORE);

    // Remove real Win32 frame bits, not just Flutter's title-bar widget.
    const DWORD style = static_cast<DWORD>(style_);
    const DWORD ex_style = static_cast<DWORD>(ex_style_);
    const DWORD borderless =
        (style & ~(WS_OVERLAPPEDWINDOW | WS_MINIMIZE | WS_MAXIMIZE)) |
        WS_POPUP;
    const DWORD no_edges =
        ex_style & ~(WS_EX_DLGMODALFRAME | WS_EX_WINDOWEDGE |
                     WS_EX_CLIENTEDGE | WS_EX_STATICEDGE);
    const RECT& rect = monitor.rcMonitor;  // Full monitor, not rcWork.
    if (!WriteStyle(hwnd, GWL_STYLE, static_cast<LONG_PTR>(borderless)) ||
        !WriteStyle(hwnd, GWL_EXSTYLE, static_cast<LONG_PTR>(no_edges)) ||
        !SetWindowPos(hwnd, HWND_TOPMOST, rect.left, rect.top,
                      rect.right - rect.left, rect.bottom - rect.top,
                      SWP_FRAMECHANGED | SWP_NOOWNERZORDER | SWP_NOACTIVATE) ||
        !IsFullscreen(hwnd)) {
      Restore(hwnd);
      return false;
    }
    return true;
  }

  bool SetForeground(HWND hwnd, bool focused) {
    if (!active_) return true;
    if (hwnd != hwnd_ || !IsWindow(hwnd)) return false;
    return SetWindowPos(hwnd, (focused || was_topmost_) ? HWND_TOPMOST
                                                       : HWND_NOTOPMOST,
                        0, 0, 0, 0,
                        SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE |
                            SWP_NOOWNERZORDER) != FALSE;
  }

 private:
  static bool WriteStyle(HWND hwnd, int index, LONG_PTR value) {
    SetLastError(ERROR_SUCCESS);
    return SetWindowLongPtrW(hwnd, index, value) != 0 ||
           GetLastError() == ERROR_SUCCESS;
  }

  bool Restore(HWND hwnd) {
    if (!active_) return true;
    if (hwnd != hwnd_ || !IsWindow(hwnd)) return false;
    // WINDOWPLACEMENT preserves the normal restore rectangle even for a
    // maximized window, including its monitor/work-area placement.
    const DWORD style = static_cast<DWORD>(style_) &
                        ~(WS_MINIMIZE | WS_MAXIMIZE);
    const bool style_ok =
        WriteStyle(hwnd, GWL_STYLE, static_cast<LONG_PTR>(style));
    const bool ex_ok = WriteStyle(hwnd, GWL_EXSTYLE, ex_style_);
    const bool placement_ok = SetWindowPlacement(hwnd, &placement_) != FALSE;
    const bool frame_ok =
        SetWindowPos(hwnd, was_topmost_ ? HWND_TOPMOST : HWND_NOTOPMOST,
                     0, 0, 0, 0,
                     SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE |
                         SWP_NOOWNERZORDER | SWP_FRAMECHANGED) != FALSE;
    if (!(style_ok && ex_ok && placement_ok && frame_ok)) return false;
    active_ = false;
    hwnd_ = nullptr;
    return true;
  }

  bool active_ = false;
  bool was_topmost_ = false;
  HWND hwnd_ = nullptr;
  LONG_PTR style_ = 0;
  LONG_PTR ex_style_ = 0;
  WINDOWPLACEMENT placement_{};
};

}  // namespace cinema
#endif
