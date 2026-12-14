#ifndef CINEMA_NATIVE_DISPLAY_MODES_H_
#define CINEMA_NATIVE_DISPLAY_MODES_H_

#include <windows.h>

#include <cstdint>
#include <cwchar>
#include <optional>
#include <set>

namespace cinema {

struct NativeDisplayModes {
  int32_t width;
  int32_t height;
  int32_t current_hz;
  std::set<int32_t> other_rates;
};

inline bool ReadMode(const wchar_t* device, DWORD index, DEVMODEW& mode) {
  mode = {};
  mode.dmSize = static_cast<WORD>(sizeof(mode));
  return EnumDisplaySettingsW(device, index, &mode) != FALSE;
}

inline bool SameDesktopShape(const DEVMODEW& a, const DEVMODEW& b) {
  return a.dmPelsWidth == b.dmPelsWidth && a.dmPelsHeight == b.dmPelsHeight &&
         a.dmBitsPerPel == b.dmBitsPerPel && a.dmDisplayFlags == b.dmDisplayFlags;
}

// On-demand snapshot of the monitor with the largest window intersection.
// Never enumerate the primary display as a fallback or change any mode.
inline std::optional<NativeDisplayModes> ReadDisplayModes(HWND hwnd) {
  if (IsIconic(hwnd) || !IsWindowVisible(hwnd)) return std::nullopt;
  const auto monitor = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONULL);
  MONITORINFOEXW info{};
  info.cbSize = static_cast<DWORD>(sizeof(info));
  if (!monitor || !GetMonitorInfoW(monitor, reinterpret_cast<MONITORINFO*>(&info))) return std::nullopt;
  DEVMODEW current{};
  if (!ReadMode(info.szDevice, ENUM_CURRENT_SETTINGS, current) ||
      current.dmDisplayFrequency <= 1 || current.dmPelsWidth == 0 ||
      current.dmPelsHeight == 0) {
    return std::nullopt;
  }

  NativeDisplayModes result{static_cast<int32_t>(current.dmPelsWidth),
                            static_cast<int32_t>(current.dmPelsHeight),
                            static_cast<int32_t>(current.dmDisplayFrequency),
                            {}};
  // Mode zero initializes the Win32 enumeration cache. A bounded read avoids
  // showing a partial list if an unusual driver never ends enumeration.
  constexpr DWORD kMaxModes = 4096;
  bool finished = false;
  for (DWORD i = 0; i < kMaxModes; ++i) {
    DEVMODEW mode{};
    if (!ReadMode(info.szDevice, i, mode)) {
      if (i == 0) return std::nullopt;
      finished = true;
      break;
    }
    if (SameDesktopShape(current, mode) && mode.dmDisplayFrequency > 1 &&
        mode.dmDisplayFrequency != current.dmDisplayFrequency) {
      result.other_rates.insert(static_cast<int32_t>(mode.dmDisplayFrequency));
    }
  }

  DEVMODEW confirmed{};
  MONITORINFOEXW after{};
  after.cbSize = static_cast<DWORD>(sizeof(after));
  if (!finished || MonitorFromWindow(hwnd, MONITOR_DEFAULTTONULL) != monitor ||
      !GetMonitorInfoW(monitor, reinterpret_cast<MONITORINFO*>(&after)) ||
      std::wcscmp(info.szDevice, after.szDevice) != 0 ||
      !ReadMode(info.szDevice, ENUM_CURRENT_SETTINGS, confirmed) ||
      !SameDesktopShape(current, confirmed) ||
      confirmed.dmDisplayFrequency != current.dmDisplayFrequency) {
    return std::nullopt;
  }
  return result;
}

}  // namespace cinema
#endif  // CINEMA_NATIVE_DISPLAY_MODES_H_
