#ifndef CINEMA_NATIVE_REFRESH_TRIAL_H_
#define CINEMA_NATIVE_REFRESH_TRIAL_H_

#include "native_display_modes.h"

#include <string>

namespace cinema {

// A bounded, non-persistent preview. Deliberately excludes HDR, clones,
// multiple desktops, and baselines that GDI cannot restore unambiguously.
class NativeRefreshTrial {
 public:
  ~NativeRefreshTrial() {
    Restore();
    Disarm();
  }

  const char* status() const { return status_; }

  const char* Begin(HWND hwnd, int32_t width, int32_t height,
                    int32_t original_hz, int32_t desired_hz) {
    if (pending_) return "busy";
    if (baseline_ || width < 1 || height < 1 || original_hz < 2 ||
        desired_hz < 2 || original_hz == desired_hz ||
        GetSystemMetrics(SM_REMOTESESSION) ||
        GetSystemMetrics(SM_CMONITORS) != 1 || IsIconic(hwnd) ||
        !IsWindowVisible(hwnd)) {
      return "unsupported";
    }
    const auto screen = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONULL);
    MONITORINFOEXW info{};
    info.cbSize = static_cast<DWORD>(sizeof(info));
    if (!screen || !GetMonitorInfoW(screen,
                                   reinterpret_cast<MONITORINFO*>(&info))) {
      return "unsupported";
    }
    const wchar_t* device = info.szDevice;
    const auto signal = ReadSignal(device);
    const auto monitor_path = signal ? TargetPath(*signal) : std::wstring{};
    DEVMODEW current{}, registry{};
    if (!signal || monitor_path.empty() || !KnownSdr(*signal) ||
        !ReadMode(device, ENUM_CURRENT_SETTINGS, current) ||
        !ReadMode(device, ENUM_REGISTRY_SETTINGS, registry) ||
        !SameMode(current, registry) ||
        current.dmPelsWidth != static_cast<DWORD>(width) ||
        current.dmPelsHeight != static_cast<DWORD>(height) ||
        current.dmDisplayFrequency != static_cast<DWORD>(original_hz) ||
        (current.dmDisplayFlags & DM_INTERLACED) ||
        static_cast<uint64_t>(signal->rate.Numerator) !=
            static_cast<uint64_t>(original_hz) * signal->rate.Denominator) {
      return "unsupported";
    }

    DEVMODEW target{};
    bool found = false;
    for (DWORD i = 0; i < 4096 && ReadMode(device, i, target); ++i) {
      if (SameDesktopShape(target, current) &&
          target.dmDisplayFrequency == static_cast<DWORD>(desired_hz)) {
        found = true;
        break;
      }
    }
    if (!found || !Change(device, current, CDS_TEST) ||
        !Change(device, target, CDS_TEST)) {
      return "unsupported";
    }
    // Revalidate after test calls; don't operate on an obsolete selection.
    DEVMODEW confirmed{};
    const auto fresh = ReadSignal(device);
    if (!fresh || !SameTarget(*signal, *fresh) ||
        TargetPath(*fresh) != monitor_path || !KnownSdr(*fresh) ||
        fresh->rate.Numerator != signal->rate.Numerator ||
        fresh->rate.Denominator != signal->rate.Denominator ||
        GetSystemMetrics(SM_CMONITORS) != 1 ||
        MonitorFromWindow(hwnd, MONITOR_DEFAULTTONULL) != screen ||
        !ReadMode(device, ENUM_CURRENT_SETTINGS, confirmed) ||
        !SameMode(current, confirmed)) {
      return "unsupported";
    }

    // Use the native message loop, not a Flutter countdown. Arm before
    // touching the display so a failed timer never leaves a changed mode.
    timer_ = SetTimer(nullptr, 0, 1000, &Timeout);
    if (!timer_) return "unsupported";
    pending_ = this;
    deadline_ = GetTickCount64() + 12000;
    retry_until_ = deadline_ + 6000;
    baseline_ = current;
    signal_ = *signal;
    device_ = device;
    monitor_path_ = monitor_path;
    trial_hz_ = target.dmDisplayFrequency;
    status_ = "active";
    if (!Change(device_.c_str(), target, 0) ||
        !ReadMode(device_.c_str(), ENUM_CURRENT_SETTINGS, confirmed) ||
        !SameMode(target, confirmed)) {
      Restore();
      return baseline_ ? status_ : "switch_failed";
    }
    return status_;
  }

  const char* Restore() {
    if (!baseline_) return status_;
    if (restoring_) return status_;
    restoring_ = true;
    const auto result = RestoreMode();
    restoring_ = false;
    return result;
  }

 private:
  const char* RestoreMode() {
    const auto now = ReadSignal(device_.c_str());
    DEVMODEW current{};
    if (!now || !signal_ || !SameTarget(*signal_, *now) ||
        TargetPath(*now) != monitor_path_ ||
        !ReadMode(device_.c_str(), ENUM_CURRENT_SETTINGS, current)) {
      return WaitForRestore();
    }
    if (SameMode(*baseline_, current) && SameRate(*signal_, *now)) {
      baseline_.reset();
      Disarm();
      return status_ = "restored";
    }
    if (!SameDesktopShape(*baseline_, current) ||
        (current.dmDisplayFrequency != trial_hz_ &&
         current.dmDisplayFrequency != baseline_->dmDisplayFrequency)) {
      baseline_.reset();
      Disarm();
      return status_ = "changed_elsewhere";
    }
    if (!Change(device_.c_str(), *baseline_, 0)) {
      return WaitForRestore();
    }
    const auto check = ReadSignal(device_.c_str());
    if (!check || !SameTarget(*signal_, *check) ||
        TargetPath(*check) != monitor_path_ || !SameRate(*signal_, *check) ||
        !ReadMode(device_.c_str(), ENUM_CURRENT_SETTINGS, current) ||
        !SameMode(*baseline_, current)) {
      return WaitForRestore();
    }
    baseline_.reset();
    Disarm();
    return status_ = "restored";
  }

  const char* WaitForRestore() {
    if (timer_ && GetTickCount64() < retry_until_) {
      deadline_ = GetTickCount64();
      return status_ = "restoring";
    }
    Disarm();
    return status_ = "restore_failed";
  }

  void Disarm() {
    if (timer_) KillTimer(nullptr, timer_);
    timer_ = 0;
    if (pending_ == this) pending_ = nullptr;
  }

  static bool SameMode(const DEVMODEW& a, const DEVMODEW& b) {
    return SameDesktopShape(a, b) && a.dmDisplayFrequency == b.dmDisplayFrequency;
  }
  static bool SameRate(const DisplaySignal& a, const DisplaySignal& b) {
    return static_cast<uint64_t>(a.rate.Numerator) * b.rate.Denominator ==
           static_cast<uint64_t>(b.rate.Numerator) * a.rate.Denominator;
  }
  static std::wstring TargetPath(const DisplaySignal& signal) {
    DISPLAYCONFIG_TARGET_DEVICE_NAME name{};
    name.header.type = DISPLAYCONFIG_DEVICE_INFO_GET_TARGET_NAME;
    name.header.size = static_cast<UINT32>(sizeof(name));
    name.header.adapterId = signal.adapter;
    name.header.id = signal.target;
    if (DisplayConfigGetDeviceInfo(&name.header) != ERROR_SUCCESS) return {};
    return name.monitorDevicePath;
  }
  static bool KnownSdr(const DisplaySignal& signal) {
    DISPLAYCONFIG_GET_ADVANCED_COLOR_INFO color{};
    color.header.type = DISPLAYCONFIG_DEVICE_INFO_GET_ADVANCED_COLOR_INFO;
    color.header.size = static_cast<UINT32>(sizeof(color));
    color.header.adapterId = signal.adapter;
    color.header.id = signal.target;
    return DisplayConfigGetDeviceInfo(&color.header) == ERROR_SUCCESS &&
           !color.advancedColorEnabled;
  }
  static bool Change(const wchar_t* device, DEVMODEW mode, DWORD flags) {
    // Limit the request to frequency; the supplied mode comes from the driver.
    mode.dmFields = DM_DISPLAYFREQUENCY;
    return ChangeDisplaySettingsExW(device, &mode, nullptr, flags, nullptr) ==
           DISP_CHANGE_SUCCESSFUL;
  }
  static void CALLBACK Timeout(HWND, UINT, UINT_PTR id, DWORD) {
    if (pending_ && pending_->timer_ == id &&
        GetTickCount64() >= pending_->deadline_) {
      pending_->Restore();
    }
  }

  static inline thread_local NativeRefreshTrial* pending_ = nullptr;
  UINT_PTR timer_ = 0;
  ULONGLONG deadline_ = 0;
  ULONGLONG retry_until_ = 0;
  bool restoring_ = false;
  std::optional<DEVMODEW> baseline_;
  std::optional<DisplaySignal> signal_;
  std::wstring device_;
  std::wstring monitor_path_;
  DWORD trial_hz_ = 0;
  const char* status_ = "idle";
};

}  // namespace cinema
#endif  // CINEMA_NATIVE_REFRESH_TRIAL_H_
