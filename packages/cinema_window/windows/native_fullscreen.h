#ifndef CINEMA_NATIVE_FULLSCREEN_H_
#define CINEMA_NATIVE_FULLSCREEN_H_

#include <windows.h>
#include <commctrl.h>

#include <chrono>
#include <cmath>
#include <functional>
#include <utility>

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

  // Resize the same HWND in place. Timer messages let Windows paint the live
  // content between geometry changes without blocking Flutter's message loop.
  void AnimateFullscreen(HWND hwnd, bool target, Completion done) {
    if (!IsWindow(hwnd) || animation_hwnd_) {
      done(false);
      return;
    }
    if (target == active_ || IsIconic(hwnd) || !IsWindowVisible(hwnd)) {
      done(SetFullscreen(hwnd, target));
      return;
    }

    RECT from{}, to{};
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
    }

    if (EqualRect(&from, &to) ||
        !SetWindowSubclass(hwnd, &AnimationProc, kTimerId,
                           reinterpret_cast<DWORD_PTR>(this))) {
      done(target ? CommitEntry(hwnd, to, false) : Restore(hwnd));
      return;
    }
    animation_hwnd_ = hwnd;
    animation_from_ = from;
    animation_to_ = to;
    last_frame_ = from;
    animation_entering_ = target;
    animation_start_ = Clock::now();
    completion_ = std::move(done);
    // Each step also resizes Flutter and the separate HDR output window.
    if (!SetTimer(hwnd, kTimerId, 15, nullptr)) FinishAnimation();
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
  static constexpr UINT_PTR kTimerId = 0x4A4646;
  using Clock = std::chrono::steady_clock;
  static constexpr double kDurationMs = 220.0;
  static constexpr UINT kMoveFlags = SWP_NOOWNERZORDER | SWP_NOACTIVATE;

  bool PrepareEntry(HWND hwnd, RECT* destination, bool keep_bounds) {
    MONITORINFO monitor{};
    monitor.cbSize = sizeof(MONITORINFO);
    WINDOWPLACEMENT placement{};
    placement.length = sizeof(WINDOWPLACEMENT);
    RECT initial{};
    if (!GetMonitorInfoW(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST),
                         &monitor) ||
        !GetWindowPlacement(hwnd, &placement) ||
        !GetWindowRect(hwnd, &initial)) {
      return false;
    }

    hwnd_ = hwnd;
    placement_ = placement;
    windowed_bounds_ = initial;
    *destination = monitor.rcMonitor;  // Full monitor, not rcWork.
    style_ = GetWindowLongPtrW(hwnd, GWL_STYLE);
    ex_style_ = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
    was_topmost_ = (ex_style_ & WS_EX_TOPMOST) != 0;
    active_ = true;  // Retain the snapshot even on a partial failure.

    if (IsZoomed(hwnd) || IsIconic(hwnd)) ShowWindow(hwnd, SW_RESTORE);

    const DWORD style = static_cast<DWORD>(style_);
    const DWORD ex_style = static_cast<DWORD>(ex_style_);
    const DWORD borderless =
        (style & ~(WS_OVERLAPPEDWINDOW | WS_MINIMIZE | WS_MAXIMIZE)) |
        WS_POPUP;
    const DWORD no_edges =
        ex_style & ~(WS_EX_DLGMODALFRAME | WS_EX_WINDOWEDGE |
                     WS_EX_CLIENTEDGE | WS_EX_STATICEDGE);
    if (!WriteStyle(hwnd, GWL_STYLE, static_cast<LONG_PTR>(borderless)) ||
        !WriteStyle(hwnd, GWL_EXSTYLE, static_cast<LONG_PTR>(no_edges)) ||
        (keep_bounds && !Move(hwnd, initial, HWND_TOPMOST, SWP_FRAMECHANGED))) {
      Restore(hwnd);
      return false;
    }
    return true;
  }

  bool CommitEntry(HWND hwnd, const RECT& destination, bool recalc_frame = true) {
    if (Move(hwnd, destination, HWND_TOPMOST,
             recalc_frame ? SWP_FRAMECHANGED : SWP_NOZORDER) &&
        IsFullscreen(hwnd)) {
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
      self->active_ = false;
      self->hwnd_ = nullptr;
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
    if (!Move(animation_hwnd_, frame, nullptr, SWP_NOZORDER | SWP_NOSENDCHANGING)) {
      FinishAnimation();
    }
  }

  void FinishAnimation() {
    const HWND hwnd = animation_hwnd_;
    auto done = std::move(completion_);
    StopTimer();
    const bool ok = animation_entering_ ? CommitEntry(hwnd, animation_to_, false)
                                       : Restore(hwnd);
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

  HWND hwnd_ = nullptr;
  WINDOWPLACEMENT placement_{};
  RECT windowed_bounds_{};
  LONG_PTR style_ = 0;
  LONG_PTR ex_style_ = 0;
  bool active_ = false;
  bool was_topmost_ = false;
  HWND animation_hwnd_ = nullptr;
  RECT animation_from_{}, animation_to_{}, last_frame_{};
  Clock::time_point animation_start_{};
  bool animation_entering_ = false;
  Completion completion_;
};

}  // namespace cinema
#endif
