#ifndef CINEMA_NATIVE_FULLSCREEN_H_
#define CINEMA_NATIVE_FULLSCREEN_H_

#include <windows.h>
#include <commctrl.h>
#include <dwmapi.h>

#include <chrono>
#include <cmath>
#include <functional>
#include <utility>

#include "native_fullscreen_preview.h"

namespace cinema {

// All operations run on the HWND owner thread. No global window lookup,
// display-mode changes or manipulation of the taskbar itself.
class NativeFullscreen {
 public:
  using Completion = std::function<void(bool)>;

  NativeFullscreen() = default;
  NativeFullscreen(const NativeFullscreen&) = delete;
  NativeFullscreen& operator=(const NativeFullscreen&) = delete;
  ~NativeFullscreen() { StopTimer(); }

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
    if (!IsWindow(hwnd) || animation_hwnd_) return false;
    if (!target) return Restore(hwnd);
    if (active_) return IsFullscreen(hwnd);

    RECT destination{};
    return PrepareEntry(hwnd, &destination, false) &&
           CommitEntry(hwnd, destination);
  }

  // Prefer a compositor-only transition for playback: Flutter's Windows
  // view can wait for a freshly sized frame in each WM_SIZE, and the HDR
  // host also resizes independently. Fall back to the real HWND where a
  // compositor preview isn't available.
  void AnimateFullscreen(HWND hwnd, bool target, Completion done,
                         bool composited = false, bool native_video = false) {
    if (!IsWindow(hwnd) || animation_hwnd_) {
      done(false);
      return;
    }
    if (target == active_ || IsIconic(hwnd) || !IsWindowVisible(hwnd)) {
      done(SetFullscreen(hwnd, target));
      return;
    }
    // A previous caller may not have acknowledged its final Flutter frame.
    preview_.Reset();

    RECT from{}, to{};
    if (composited && FullscreenClientBounds(hwnd, &from) &&
        GetTransitionTarget(hwnd, target, &to) && !EqualRect(&from, &to) &&
        preview_.Begin(hwnd, native_video, from)) {
      if (!StartAnimation(hwnd, target, from, to, &done)) {
        preview_.Reset();
        done(SetFullscreen(hwnd, target));
      }
      return;
    }

    if (target) {
      if (!PrepareEntry(hwnd, &to, true)) {
        done(false);
        return;
      }
      from = windowed_bounds_;
    } else {
      if (hwnd != hwnd_ || !GetWindowRect(hwnd, &from)) {
        done(false);
        return;
      }
      to = windowed_bounds_;
      BeginFrameTransition(hwnd);
    }

    if (EqualRect(&from, &to) ||
        !StartAnimation(hwnd, target, from, to, &done)) {
      done(target ? CommitEntry(hwnd, to, false) : Restore(hwnd, true));
    }
  }

  void FinishPreview() {
    if (!animation_hwnd_ && preview_.active()) {
      DwmFlush();
      preview_.Reset();
    }
  }

  bool SetForeground(HWND hwnd, bool focused) {
    if (!active_) return true;
    if (hwnd != hwnd_ || !IsWindow(hwnd)) return false;
    const bool topmost = focused || was_topmost_;
    if (((GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & WS_EX_TOPMOST) != 0) ==
        topmost) {
      return true;
    }
    return SetWindowPos(hwnd, topmost ? HWND_TOPMOST : HWND_NOTOPMOST,
                        0, 0, 0, 0,
                        SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE |
                            SWP_NOOWNERZORDER) != FALSE;
  }

 private:
  bool GetTransitionTarget(HWND hwnd, bool target, RECT* bounds) const {
    if (!target) {
      if (hwnd != hwnd_) return false;
      if (MonitorFromRect(&windowed_preview_bounds_, MONITOR_DEFAULTTONULL) !=
          windowed_monitor_) {
        return false;
      }
      *bounds = windowed_preview_bounds_;
      return true;
    }
    MONITORINFO monitor{};
    monitor.cbSize = sizeof(MONITORINFO);
    if (!GetMonitorInfoW(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST),
                         &monitor)) {
      return false;
    }
    *bounds = monitor.rcMonitor;
    return true;
  }

  bool StartAnimation(HWND hwnd, bool target, const RECT& from, const RECT& to,
                      Completion* done) {
    if (!SetWindowSubclass(hwnd, &AnimationProc, kTimerId,
                           reinterpret_cast<DWORD_PTR>(this))) {
      return false;
    }
    animation_hwnd_ = hwnd;
    animation_from_ = from;
    animation_to_ = to;
    last_frame_ = from;
    animation_entering_ = target;
    animation_start_ = Clock::now();
    completion_ = std::move(*done);
    if (!SetTimer(hwnd, kTimerId, 15, nullptr)) FinishAnimation();
    return true;
  }

  static constexpr UINT_PTR kTimerId = 0x4A4646;
  using Clock = std::chrono::steady_clock;
  static constexpr double kDurationMs = 220.0;
  static constexpr UINT kMoveFlags =
      SWP_NOOWNERZORDER | SWP_NOACTIVATE | SWP_DEFERERASE;

  void BeginFrameTransition(HWND hwnd) {
    if (transitions_disabled_) return;
    // This HWND is frameless even in windowed mode. Do not bring back the
    // system accent outline when restoring its resize styles. Older Windows
    // versions reject this attribute, leaving their window rendering intact.
    constexpr COLORREF no_border = DWMWA_COLOR_NONE;
    DwmSetWindowAttribute(hwnd, DWMWA_BORDER_COLOR, &no_border,
                          sizeof(no_border));
    constexpr BOOL disabled = TRUE;
    transitions_disabled_ = SUCCEEDED(DwmSetWindowAttribute(
        hwnd, DWMWA_TRANSITIONS_FORCEDISABLED, &disabled, sizeof(disabled)));
  }

  void EndFrameTransition(HWND hwnd) {
    if (!transitions_disabled_) return;
    constexpr BOOL disabled = FALSE;
    DwmSetWindowAttribute(hwnd, DWMWA_TRANSITIONS_FORCEDISABLED, &disabled,
                          sizeof(disabled));
    transitions_disabled_ = false;
  }

  bool PrepareEntry(HWND hwnd, RECT* destination, bool keep_bounds) {
    const auto window_monitor = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
    MONITORINFO monitor{};
    monitor.cbSize = sizeof(MONITORINFO);
    WINDOWPLACEMENT placement{};
    placement.length = sizeof(WINDOWPLACEMENT);
    RECT initial{};
    if (!GetMonitorInfoW(window_monitor, &monitor) ||
        !GetWindowPlacement(hwnd, &placement) ||
        !GetWindowRect(hwnd, &initial)) {
      return false;
    }

    hwnd_ = hwnd;
    placement_ = placement;
    windowed_bounds_ = initial;
    if (!FullscreenClientBounds(hwnd, &windowed_preview_bounds_)) {
      windowed_preview_bounds_ = initial;
    }
    windowed_monitor_ = window_monitor;
    windowed_work_area_ = monitor.rcWork;
    *destination = monitor.rcMonitor;  // Full monitor, not rcWork.
    style_ = GetWindowLongPtrW(hwnd, GWL_STYLE);
    ex_style_ = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
    was_topmost_ = (ex_style_ & WS_EX_TOPMOST) != 0;
    active_ = true;  // Retain the snapshot even on a partial failure.

    BeginFrameTransition(hwnd);
    const bool was_iconic = IsIconic(hwnd);
    const bool was_zoomed = IsZoomed(hwnd);
    if (keep_bounds && was_zoomed) {
      // A normal SW_RESTORE first jumps to the old, smaller restore bounds.
      // Unmaximize at the current size instead; keep the snapshot intact.
      auto at_current_size = placement;
      at_current_size.flags = 0;
      at_current_size.showCmd = SW_SHOWNOACTIVATE;
      at_current_size.rcNormalPosition = initial;
      if ((ex_style_ & WS_EX_TOOLWINDOW) == 0) {
        OffsetRect(&at_current_size.rcNormalPosition,
                   monitor.rcMonitor.left - monitor.rcWork.left,
                   monitor.rcMonitor.top - monitor.rcWork.top);
      }
      if (!SetWindowPlacement(hwnd, &at_current_size)) {
        Restore(hwnd);
        return false;
      }
    } else if (was_zoomed || was_iconic) {
      ShowWindow(hwnd, SW_RESTORE);
    }

    const DWORD style = static_cast<DWORD>(style_);
    const DWORD ex_style = static_cast<DWORD>(ex_style_);
    const DWORD borderless =
        (style & ~(WS_OVERLAPPEDWINDOW | WS_MINIMIZE | WS_MAXIMIZE)) |
        WS_POPUP;
    const DWORD no_edges =
        ex_style & ~(WS_EX_DLGMODALFRAME | WS_EX_WINDOWEDGE |
                     WS_EX_CLIENTEDGE | WS_EX_STATICEDGE);
    const UINT frame_flags = SWP_FRAMECHANGED | SWP_NOSENDCHANGING |
        ((was_zoomed || was_iconic) ? 0 : SWP_NOMOVE | SWP_NOSIZE);
    if (!WriteStyle(hwnd, GWL_STYLE, static_cast<LONG_PTR>(borderless)) ||
        !WriteStyle(hwnd, GWL_EXSTYLE, static_cast<LONG_PTR>(no_edges)) ||
        (keep_bounds && !Move(hwnd, initial, HWND_TOPMOST, frame_flags))) {
      Restore(hwnd);
      return false;
    }
    return true;
  }

  bool CommitEntry(HWND hwnd, const RECT& destination, bool recalc_frame = true) {
    RECT current{};
    const bool placed =
        (!recalc_frame && GetWindowRect(hwnd, &current) &&
         EqualRect(&current, &destination)) ||
        Move(hwnd, destination, HWND_TOPMOST,
             (recalc_frame ? SWP_FRAMECHANGED : SWP_NOZORDER) |
                 SWP_NOSENDCHANGING);
    if (placed &&
        IsFullscreen(hwnd)) {
      EndFrameTransition(hwnd);
      return true;
    }
    Restore(hwnd);
    return false;
  }

  static bool Move(HWND hwnd, const RECT& bounds, HWND z_order, UINT flags) {
    return SetWindowPos(hwnd, z_order, bounds.left, bounds.top,
                        bounds.right - bounds.left,
                        bounds.bottom - bounds.top, flags | kMoveFlags) != FALSE;
  }

  static LRESULT CALLBACK AnimationProc(HWND hwnd, UINT message, WPARAM wp,
                                        LPARAM lp, UINT_PTR, DWORD_PTR data) {
    auto* self = reinterpret_cast<NativeFullscreen*>(data);
    if (message == WM_TIMER && wp == kTimerId) {
      self->Tick();
      return 0;
    }
    if (message == WM_NCDESTROY) {
      auto done = std::move(self->completion_);
      self->StopTimer();
      self->preview_.Reset();
      self->active_ = false;
      self->hwnd_ = nullptr;
      self->transitions_disabled_ = false;
      if (done) done(false);
    }
    return DefSubclassProc(hwnd, message, wp, lp);
  }

  void Tick() {
    const auto elapsed = std::chrono::duration<double, std::milli>(
        Clock::now() - animation_start_).count();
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
    if (EqualRect(&frame, &last_frame_)) return;
    last_frame_ = frame;
    const bool moved = preview_.active()
                           ? preview_.Place(frame)
                           : Move(animation_hwnd_, frame, nullptr,
                                  SWP_NOZORDER | SWP_NOSENDCHANGING);
    if (!moved) {
      FinishAnimation();
    }
  }

  void FinishAnimation() {
    const HWND hwnd = animation_hwnd_;
    auto done = std::move(completion_);
    StopTimer();
    if (preview_.active()) {
      const bool at_destination = preview_.Place(animation_to_);
      if (at_destination) preview_.FreezeAtHandoff();
      // Only commit the real playback window at the end of the animation.
      const bool ok = SetFullscreen(hwnd, animation_entering_);
      if (ok && at_destination) {
        preview_.AwaitFinalFrame();
      } else {
        preview_.Reset();
      }
      if (done) done(ok);
      return;
    }
    const bool ok = animation_entering_ ? CommitEntry(hwnd, animation_to_, false)
                                       : Restore(hwnd, true);
    if (done) done(ok);
  }

  void StopTimer() {
    if (!animation_hwnd_) return;
    KillTimer(animation_hwnd_, kTimerId);
    RemoveWindowSubclass(animation_hwnd_, &AnimationProc, kTimerId);
    animation_hwnd_ = nullptr;
  }

  static bool WriteStyle(HWND hwnd, int index, LONG_PTR value) {
    SetLastError(ERROR_SUCCESS);
    return SetWindowLongPtrW(hwnd, index, value) != 0 ||
           GetLastError() == ERROR_SUCCESS;
  }

  bool Restore(HWND hwnd, bool animated = false) {
    if (!active_) return true;
    if (hwnd != hwnd_ || !IsWindow(hwnd)) return false;
    BeginFrameTransition(hwnd);
    // WINDOWPLACEMENT preserves the normal restore rectangle even for a
    // maximized window, including its monitor/work-area placement.
    const DWORD style = static_cast<DWORD>(style_) &
                        ~(WS_MINIMIZE | WS_MAXIMIZE);
    const bool style_ok =
        WriteStyle(hwnd, GWL_STYLE, static_cast<LONG_PTR>(style));
    const bool ex_ok = WriteStyle(hwnd, GWL_EXSTYLE, ex_style_);
    const auto z_order = was_topmost_ ? HWND_TOPMOST : HWND_NOTOPMOST;
    MONITORINFO monitor{};
    monitor.cbSize = sizeof(MONITORINFO);
    const auto current_monitor =
        MonitorFromRect(&windowed_bounds_, MONITOR_DEFAULTTONULL);
    // Bundle the last resize, windowed frame and z-order into one update.
    // Maximize/minimize and display changes still need WINDOWPLACEMENT.
    bool placed = animated && placement_.showCmd == SW_SHOWNORMAL &&
        current_monitor == windowed_monitor_ &&
        GetMonitorInfoW(current_monitor, &monitor) &&
        EqualRect(&monitor.rcWork, &windowed_work_area_) &&
        Move(hwnd, windowed_bounds_, z_order,
             SWP_FRAMECHANGED | SWP_NOSENDCHANGING);
    if (!placed) {
      const bool placement_ok = SetWindowPlacement(hwnd, &placement_) != FALSE;
      const bool frame_ok =
          Move(hwnd, windowed_bounds_, z_order, SWP_NOMOVE | SWP_NOSIZE |
              SWP_FRAMECHANGED | SWP_NOSENDCHANGING);
      placed = placement_ok && frame_ok;
    }
    EndFrameTransition(hwnd);
    if (!(style_ok && ex_ok && placed)) return false;
    active_ = false;
    hwnd_ = nullptr;
    return true;
  }

  HWND hwnd_ = nullptr;
  WINDOWPLACEMENT placement_{};
  HMONITOR windowed_monitor_ = nullptr;
  RECT windowed_bounds_{}, windowed_preview_bounds_{}, windowed_work_area_{};
  LONG_PTR style_ = 0;
  LONG_PTR ex_style_ = 0;
  bool active_ = false;
  bool was_topmost_ = false;
  bool transitions_disabled_ = false;
  HWND animation_hwnd_ = nullptr;
  RECT animation_from_{}, animation_to_{}, last_frame_{};
  Clock::time_point animation_start_{};
  bool animation_entering_ = false;
  Completion completion_;
  FullscreenPreview preview_;
};

}  // namespace cinema
#endif
