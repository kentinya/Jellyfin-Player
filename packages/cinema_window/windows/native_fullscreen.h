#ifndef CINEMA_NATIVE_FULLSCREEN_H_
#define CINEMA_NATIVE_FULLSCREEN_H_

#include <windows.h>
#include <commctrl.h>
#include <dwmapi.h>

#include <cwchar>

namespace cinema {

// This plugin owns fullscreen for the already-frameless Flutter runner.
// Keep the original frame and live render surfaces; resize only their bounds.
class NativeFullscreen {
 public:
  NativeFullscreen() = default;
  NativeFullscreen(const NativeFullscreen&) = delete;
  NativeFullscreen& operator=(const NativeFullscreen&) = delete;
  ~NativeFullscreen() { Detach(); }

  static void ConfigureFramelessBorder(HWND hwnd) {
    // Keep WS_THICKFRAME for native resize hit testing, maximize and snap,
    // but remove the caption/border styles and the separate DWM outline,
    // rounded corners and shadow. Do this once, not during fullscreen.
    const auto style = GetWindowLongPtrW(hwnd, GWL_STYLE);
    const auto ex_style = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
    SetWindowLongPtrW(hwnd, GWL_STYLE, style & ~WS_CAPTION);
    // Win32 can derive WS_EX_WINDOWEDGE from WS_THICKFRAME. Keep native
    // resizing and suppress the visible non-client frame via DWM below.
    SetWindowLongPtrW(hwnd, GWL_EXSTYLE,
                      ex_style & ~(WS_EX_CLIENTEDGE | WS_EX_STATICEDGE |
                                   WS_EX_DLGMODALFRAME));
    constexpr DWMNCRENDERINGPOLICY no_frame = DWMNCRP_DISABLED;
    DwmSetWindowAttribute(hwnd, DWMWA_NCRENDERING_POLICY, &no_frame,
                          sizeof(no_frame));
    constexpr COLORREF no_border = DWMWA_COLOR_NONE;
    DwmSetWindowAttribute(hwnd, DWMWA_BORDER_COLOR, &no_border,
                          sizeof(no_border));
    constexpr DWM_WINDOW_CORNER_PREFERENCE square = DWMWCP_DONOTROUND;
    DwmSetWindowAttribute(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, &square,
                          sizeof(square));
    SetWindowPos(hwnd, nullptr, 0, 0, 0, 0,
                 SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER |
                     SWP_NOOWNERZORDER | SWP_NOACTIVATE);
  }

  bool IsFullscreen(HWND hwnd) const {
    if (hwnd != hwnd_ || !IsWindow(hwnd) || IsZoomed(hwnd) || IsIconic(hwnd)) {
      return false;
    }
    MONITORINFO monitor{};
    monitor.cbSize = sizeof(monitor);
    RECT outer{}, client{};
    return GetMonitorInfoW(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST),
                           &monitor) &&
           GetWindowRect(hwnd, &outer) && ClientBounds(hwnd, &client) &&
           EqualRect(&outer, &monitor.rcMonitor) &&
           EqualRect(&client, &monitor.rcMonitor);
  }

  bool SetFullscreen(HWND hwnd, bool target) {
    if (!IsWindow(hwnd) || positioning_) return false;
    if (target && hwnd_) return IsFullscreen(hwnd);
    if (!target && !hwnd_) return true;

    // Flutter may pump Windows messages while handling a synchronous resize.
    // Don't start a second placement before the first one has committed.
    positioning_ = true;
    ProtectVideo(VideoHostBehind(hwnd));
    RECT destination{};
    const bool ok = target
                        ? PrepareEntry(hwnd, &destination) &&
                              CommitEntry(hwnd, destination)
                        : Restore(hwnd);
    ProtectVideo(nullptr);
    positioning_ = false;
    return ok;
  }

  bool SetForeground(HWND hwnd, bool focused) {
    if (!hwnd_) return true;
    if (hwnd != hwnd_ || !IsWindow(hwnd)) return false;
    return SetTopmost(hwnd, focused || was_topmost_);
  }

 private:
  static constexpr UINT_PTR kSubclassId = 0x4A4646;
  static constexpr UINT kMoveFlags = SWP_NOOWNERZORDER | SWP_NOACTIVATE |
                                    SWP_NOSENDCHANGING | SWP_DEFERERASE;
  // Don't let Win32 preserve a strip of the old Flutter client (notably
  // the caption at its old origin) and blit it into the resized client.
  static constexpr UINT kFlutterResizeFlags = SWP_NOCOPYBITS;

  static bool ClientBounds(HWND window, RECT* bounds) {
    POINT origin{};
    if (!GetClientRect(window, bounds) || !ClientToScreen(window, &origin) ||
        IsRectEmpty(bounds)) {
      return false;
    }
    OffsetRect(bounds, origin.x, origin.y);
    return true;
  }

  static HWND VideoHostBehind(HWND owner) {
    // media_kit_hdr 0.1.0 keeps its separate top-level HWND just below the
    // Flutter window. Never touch an unrelated application or window.
    const HWND host = GetWindow(owner, GW_HWNDNEXT);
    if (!host || !IsWindowVisible(host)) return nullptr;
    DWORD process = 0;
    wchar_t name[48]{};
    if (GetWindowThreadProcessId(host, &process) != GetCurrentThreadId() ||
        process != GetCurrentProcessId() ||
        !GetClassNameW(host, name, 48) ||
        std::wcscmp(name, L"MEDIA_KIT_HDR_HOST_WINDOW") != 0) {
      return nullptr;
    }
    return host;
  }

  static HDWP DeferBounds(HDWP batch, HWND hwnd, HWND after, const RECT& rect,
                          UINT flags) {
    return DeferWindowPos(batch, hwnd, after, rect.left, rect.top,
                          rect.right - rect.left, rect.bottom - rect.top,
                          kMoveFlags | flags);
  }

  static LRESULT CALLBACK VideoProc(HWND hwnd, UINT message, WPARAM wp,
                                    LPARAM lp, UINT_PTR id, DWORD_PTR data) {
    auto* self = reinterpret_cast<NativeFullscreen*>(data);
    // The D3D video will repaint this surface. Don't paint the media plugin's
    // black class brush between its last frame and the new-sized frame.
    if (message == WM_ERASEBKGND) return 1;
    if (message == WM_NCDESTROY) {
      RemoveWindowSubclass(hwnd, &VideoProc, id);
      self->video_hwnd_ = nullptr;
    }
    return DefSubclassProc(hwnd, message, wp, lp);
  }

  void ProtectVideo(HWND video) {
    if (video == video_hwnd_) return;
    if (video_hwnd_) {
      RemoveWindowSubclass(video_hwnd_, &VideoProc, kSubclassId);
      video_hwnd_ = nullptr;
    }
    if (video && SetWindowSubclass(video, &VideoProc, kSubclassId,
                                   reinterpret_cast<DWORD_PTR>(this))) {
      video_hwnd_ = video;
    }
  }

  bool Move(HWND hwnd, const RECT& rect, HWND after) {
    // The verified host can briefly leave the adjacent z-order position as
    // the owner switches topmost bands. Keep it paired for this resize;
    // VideoProc clears the stored HWND if that host is destroyed.
    const HWND video = video_hwnd_ && IsWindowVisible(video_hwnd_)
                           ? video_hwnd_ : VideoHostBehind(hwnd);
    if (video) {
      ProtectVideo(video);
      // Resize the same two live surfaces in one window-position transaction.
      // Keep HDR behind Flutter; the media plugin still maintains its z-order.
      HDWP batch = BeginDeferWindowPos(2);
      if (batch) batch = DeferBounds(batch, video, nullptr, rect, SWP_NOZORDER);
      if (batch) {
        batch = DeferBounds(batch, hwnd, after, rect, kFlutterResizeFlags);
      }
      if (batch && EndDeferWindowPos(batch)) return true;
      // Preserve pairing even if the system rejects the batch. The media
      // plugin also resyncs its own window when the owner receives WM_SIZE.
      SetWindowPos(video, nullptr, rect.left, rect.top, rect.right - rect.left,
                   rect.bottom - rect.top, kMoveFlags | SWP_NOZORDER);
    }
    return SetWindowPos(hwnd, after, rect.left, rect.top,
                        rect.right - rect.left, rect.bottom - rect.top,
                        kMoveFlags | kFlutterResizeFlags) != FALSE;
  }

  static bool SetTopmost(HWND hwnd, bool topmost) {
    const bool current =
        (GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & WS_EX_TOPMOST) != 0;
    return current == topmost ||
           SetWindowPos(hwnd, topmost ? HWND_TOPMOST : HWND_NOTOPMOST,
                        0, 0, 0, 0,
                        kMoveFlags | SWP_NOMOVE | SWP_NOSIZE) != FALSE;
  }

  void SuppressSystemTransition(HWND hwnd) {
    if (!transitions_disabled_) {
      constexpr BOOL disabled = TRUE;
      transitions_disabled_ = SUCCEEDED(DwmSetWindowAttribute(
          hwnd, DWMWA_TRANSITIONS_FORCEDISABLED, &disabled, sizeof(disabled)));
    }
  }

  void RestoreSystemTransition(HWND hwnd) {
    if (transitions_disabled_) {
      constexpr BOOL disabled = FALSE;
      DwmSetWindowAttribute(hwnd, DWMWA_TRANSITIONS_FORCEDISABLED, &disabled,
                            sizeof(disabled));
      transitions_disabled_ = false;
    }
  }

  bool PrepareEntry(HWND hwnd, RECT* destination) {
    const auto monitor_handle = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
    MONITORINFO monitor{};
    monitor.cbSize = sizeof(monitor);
    placement_.length = sizeof(placement_);
    if (!GetMonitorInfoW(monitor_handle, &monitor) ||
        !GetWindowPlacement(hwnd, &placement_) ||
        !GetWindowRect(hwnd, &windowed_outer_) ||
        !SetWindowSubclass(hwnd, &WindowProc, kSubclassId,
                           reinterpret_cast<DWORD_PTR>(this))) {
      return false;
    }

    hwnd_ = hwnd;
    windowed_monitor_ = monitor_handle;
    windowed_work_area_ = monitor.rcWork;
    *destination = monitor.rcMonitor;
    const auto ex_style = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
    was_topmost_ = (ex_style & WS_EX_TOPMOST) != 0;
    SuppressSystemTransition(hwnd);
    if (IsZoomed(hwnd)) {
      // Leave the maximized state directly at the fullscreen rectangle.
      // Restoring the normal bounds first would paint an intermediate frame.
      auto fullscreen_placement = placement_;
      fullscreen_placement.flags = 0;
      fullscreen_placement.showCmd = SW_SHOWNOACTIVATE;
      fullscreen_placement.rcNormalPosition = *destination;
      if ((ex_style & WS_EX_TOOLWINDOW) == 0) {
        OffsetRect(&fullscreen_placement.rcNormalPosition,
                   monitor.rcMonitor.left - monitor.rcWork.left,
                   monitor.rcMonitor.top - monitor.rcWork.top);
      }
      if (!SetWindowPlacement(hwnd, &fullscreen_placement)) {
        Restore(hwnd);
        return false;
      }
    } else if (IsIconic(hwnd)) {
      ShowWindow(hwnd, SW_RESTORE);
    }
    return true;
  }

  bool CommitEntry(HWND hwnd, const RECT& rect) {
    if (Move(hwnd, rect, HWND_TOPMOST) && IsFullscreen(hwnd)) {
      RestoreSystemTransition(hwnd);
      return true;
    }
    Restore(hwnd);
    return false;
  }

  bool CanRestoreInPlace() const {
    MONITORINFO monitor{};
    monitor.cbSize = sizeof(monitor);
    const auto current =
        MonitorFromRect(&windowed_outer_, MONITOR_DEFAULTTONULL);
    return current == windowed_monitor_ && GetMonitorInfoW(current, &monitor) &&
           EqualRect(&monitor.rcWork, &windowed_work_area_);
  }

  bool Restore(HWND hwnd) {
    if (hwnd != hwnd_ || !IsWindow(hwnd)) return false;
    SuppressSystemTransition(hwnd);
    bool placed = false;
    if (!IsIconic(hwnd) && placement_.showCmd == SW_SHOWNORMAL &&
        CanRestoreInPlace()) {
      placed = Move(hwnd, windowed_outer_,
                    was_topmost_ ? HWND_TOPMOST : HWND_NOTOPMOST);
    }
    if (!placed) {
      placed = SetWindowPlacement(hwnd, &placement_) != FALSE &&
               SetTopmost(hwnd, was_topmost_);
    }
    RestoreSystemTransition(hwnd);
    if (placed) Detach();
    return placed;
  }

  static LRESULT CALLBACK WindowProc(HWND hwnd, UINT message, WPARAM wp,
                                     LPARAM lp, UINT_PTR, DWORD_PTR data) {
    auto* self = reinterpret_cast<NativeFullscreen*>(data);
    if (message == WM_NCDESTROY) self->Detach();
    // Keep resize borders functional in windowed mode, but prevent a native
    // drag/snap command from modifying the bounds owned by fullscreen.
    if (message == WM_SYSCOMMAND) {
      const auto command = wp & 0xFFF0;
      if (command == SC_MOVE || command == SC_SIZE || command == SC_MAXIMIZE) {
        return 0;
      }
    }
    const auto result = DefSubclassProc(hwnd, message, wp, lp);
    if (message == WM_NCHITTEST &&
        (result == HTCAPTION || (result >= HTLEFT && result <= HTBOTTOMRIGHT))) {
      return HTCLIENT;
    }
    return result;
  }

  void Detach() {
    ProtectVideo(nullptr);
    if (!hwnd_) return;
    RestoreSystemTransition(hwnd_);
    RemoveWindowSubclass(hwnd_, &WindowProc, kSubclassId);
    hwnd_ = nullptr;
  }

  HWND hwnd_ = nullptr;
  HWND video_hwnd_ = nullptr;
  WINDOWPLACEMENT placement_{};
  HMONITOR windowed_monitor_ = nullptr;
  RECT windowed_outer_{}, windowed_work_area_{};
  bool was_topmost_ = false;
  bool transitions_disabled_ = false;
  bool positioning_ = false;
};

}  // namespace cinema
#endif
