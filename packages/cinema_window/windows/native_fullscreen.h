#ifndef CINEMA_NATIVE_FULLSCREEN_H_
#define CINEMA_NATIVE_FULLSCREEN_H_

#include <windows.h>
#include <commctrl.h>
#include <dwmapi.h>

#include <chrono>
#include <cmath>
#include <cwchar>
#include <functional>
#include <utility>

namespace cinema {

// This plugin owns fullscreen for the already-frameless Flutter runner.
// Keep the original frame and live render surfaces; resize only their bounds.
class NativeFullscreen {
 public:
  using Completion = std::function<void(bool)>;

  NativeFullscreen() = default;
  NativeFullscreen(const NativeFullscreen&) = delete;
  NativeFullscreen& operator=(const NativeFullscreen&) = delete;
  ~NativeFullscreen() { Detach(); }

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
    if (!IsWindow(hwnd) || completion_) return false;
    if (!target) return hwnd_ ? Restore(hwnd) : true;
    if (hwnd_) return IsFullscreen(hwnd);
    RECT destination{};
    return PrepareEntry(hwnd, &destination) && CommitEntry(hwnd, destination);
  }

  void AnimateFullscreen(HWND hwnd, bool target, Completion done) {
    if (!IsWindow(hwnd) || completion_) {
      done(false);
      return;
    }
    if (target == (hwnd_ != nullptr) || IsIconic(hwnd) || !IsWindowVisible(hwnd)) {
      done(SetFullscreen(hwnd, target));
      return;
    }

    RECT from{}, to{};
    if (target) {
      if (!PrepareEntry(hwnd, &to)) {
        done(false);
        return;
      }
    } else {
      if (hwnd != hwnd_) {
        done(false);
        return;
      }
      if (!CanRestoreInPlace()) {
        done(Restore(hwnd));
        return;
      }
      // A normal window restores its exact outer rectangle. For a maximized
      // window, resize to its visible client before restoring invisible
      // maximize margins via WINDOWPLACEMENT.
      to = placement_.showCmd == SW_SHOWNORMAL ? windowed_outer_
                                               : windowed_client_;
      SuppressSystemTransition(hwnd);
    }
    if (!GetWindowRect(hwnd, &from) || EqualRect(&from, &to)) {
      done(target ? CommitEntry(hwnd, to) : Restore(hwnd));
      return;
    }

    animation_from_ = last_frame_ = from;
    animation_to_ = to;
    animation_entering_ = target;
    animation_start_ = Clock::now();
    completion_ = std::move(done);
    ProtectVideo(VideoHostBehind(hwnd));
    ScheduleTick();
  }

  bool SetForeground(HWND hwnd, bool focused) {
    if (!hwnd_) return true;
    if (hwnd != hwnd_ || !IsWindow(hwnd)) return false;
    return SetTopmost(hwnd, focused || was_topmost_);
  }

 private:
  using Clock = std::chrono::steady_clock;
  static constexpr UINT_PTR kSubclassId = 0x4A4646;
  static constexpr double kDurationMs = 220.0;
  static constexpr UINT kMoveFlags = SWP_NOOWNERZORDER | SWP_NOACTIVATE |
                                    SWP_NOSENDCHANGING | SWP_DEFERERASE;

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

  bool Move(HWND hwnd, const RECT& rect, HWND after, UINT flags) {
    // The verified host can briefly leave the adjacent z-order position as
    // the owner switches topmost bands. Keep it paired for this animation;
    // VideoProc clears the stored HWND if that host is destroyed.
    const HWND video = video_hwnd_ && IsWindowVisible(video_hwnd_)
                           ? video_hwnd_ : VideoHostBehind(hwnd);
    if (video) {
      if (completion_) ProtectVideo(video);
      // Resize the same two live surfaces in one window-position transaction.
      // Keep HDR behind Flutter; the media plugin still maintains its z-order.
      HDWP batch = BeginDeferWindowPos(2);
      if (batch) batch = DeferBounds(batch, video, nullptr, rect, SWP_NOZORDER);
      if (batch) batch = DeferBounds(batch, hwnd, after, rect, flags);
      if (batch && EndDeferWindowPos(batch)) return true;
      // Preserve pairing even if the system rejects the batch. The media
      // plugin also resyncs its own window when the owner receives WM_SIZE.
      SetWindowPos(video, nullptr, rect.left, rect.top, rect.right - rect.left,
                   rect.bottom - rect.top, kMoveFlags | SWP_NOZORDER);
    }
    return SetWindowPos(hwnd, after, rect.left, rect.top,
                        rect.right - rect.left, rect.bottom - rect.top,
                        kMoveFlags | flags) != FALSE;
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
    constexpr COLORREF no_border = DWMWA_COLOR_NONE;
    DwmSetWindowAttribute(hwnd, DWMWA_BORDER_COLOR, &no_border,
                          sizeof(no_border));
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
        !ClientBounds(hwnd, &windowed_client_) ||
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
      // Convert to a normal frameless window at its current *visible* bounds.
      // SW_RESTORE by itself would jump to the smaller normal rectangle.
      auto same_size = placement_;
      same_size.flags = 0;
      same_size.showCmd = SW_SHOWNOACTIVATE;
      same_size.rcNormalPosition = windowed_client_;
      if ((ex_style & WS_EX_TOOLWINDOW) == 0) {
        OffsetRect(&same_size.rcNormalPosition,
                   monitor.rcMonitor.left - monitor.rcWork.left,
                   monitor.rcMonitor.top - monitor.rcWork.top);
      }
      if (!SetWindowPlacement(hwnd, &same_size)) {
        Restore(hwnd);
        return false;
      }
    } else if (IsIconic(hwnd)) {
      ShowWindow(hwnd, SW_RESTORE);
    }
    return true;
  }

  bool CommitEntry(HWND hwnd, const RECT& rect) {
    if (Move(hwnd, rect, HWND_TOPMOST, 0) && IsFullscreen(hwnd)) {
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
                    was_topmost_ ? HWND_TOPMOST : HWND_NOTOPMOST, 0);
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
    if (message == WM_TIMER && wp == kSubclassId) {
      self->Tick();
      return 0;
    }
    if (message == WM_NCDESTROY) {
      auto done = std::move(self->completion_);
      self->Detach();
      if (done) done(false);
    }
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

  void ScheduleTick() {
    if (!SetTimer(hwnd_, kSubclassId, 15, nullptr)) FinishAnimation();
  }

  void Tick() {
    if (!completion_ || positioning_) return;
    // Flutter can dispatch nested Windows messages while waiting for the
    // frame for WM_SIZE. Do not start another resize inside the last one.
    KillTimer(hwnd_, kSubclassId);
    positioning_ = true;
    const auto elapsed =
        std::chrono::duration<double, std::milli>(Clock::now() - animation_start_)
            .count();
    if (elapsed >= kDurationMs) {
      FinishAnimation();
      return;
    }
    const double t = elapsed / kDurationMs;
    const double eased = t * t * (3.0 - 2.0 * t);
    const auto edge = [eased](LONG from, LONG to) {
      return std::lround(from + (static_cast<double>(to) - from) * eased);
    };
    const RECT frame{edge(animation_from_.left, animation_to_.left),
                     edge(animation_from_.top, animation_to_.top),
                     edge(animation_from_.right, animation_to_.right),
                     edge(animation_from_.bottom, animation_to_.bottom)};
    if (!EqualRect(&frame, &last_frame_)) {
      last_frame_ = frame;
      const bool moved = Move(hwnd_, frame, nullptr, SWP_NOZORDER);
      if (!hwnd_) return;
      if (!moved) {
        FinishAnimation();
        return;
      }
    }
    positioning_ = false;
    ScheduleTick();
  }

  void FinishAnimation() {
    const bool ok = animation_entering_ ? CommitEntry(hwnd_, animation_to_)
                                       : Restore(hwnd_);
    ProtectVideo(nullptr);
    positioning_ = false;
    auto done = std::move(completion_);
    if (done) done(ok);
  }

  void Detach() {
    ProtectVideo(nullptr);
    if (!hwnd_) return;
    KillTimer(hwnd_, kSubclassId);
    RestoreSystemTransition(hwnd_);
    RemoveWindowSubclass(hwnd_, &WindowProc, kSubclassId);
    hwnd_ = nullptr;
    positioning_ = false;
  }

  HWND hwnd_ = nullptr;
  HWND video_hwnd_ = nullptr;
  WINDOWPLACEMENT placement_{};
  HMONITOR windowed_monitor_ = nullptr;
  RECT windowed_outer_{}, windowed_client_{}, windowed_work_area_{};
  bool was_topmost_ = false;
  bool transitions_disabled_ = false;
  RECT animation_from_{}, animation_to_{}, last_frame_{};
  Clock::time_point animation_start_{};
  bool animation_entering_ = false;
  bool positioning_ = false;
  Completion completion_;
};

}  // namespace cinema
#endif
