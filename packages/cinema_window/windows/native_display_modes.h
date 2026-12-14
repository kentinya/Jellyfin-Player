#ifndef CINEMA_NATIVE_DISPLAY_MODES_H_
#define CINEMA_NATIVE_DISPLAY_MODES_H_

#include <windows.h>

#include <cstdint>
#include <cwchar>
#include <optional>
#include <set>
#include <vector>

namespace cinema {

struct NativeDisplayModes {
  int32_t width;
  int32_t height;
  int32_t current_hz;
  std::set<int32_t> other_rates;
  std::optional<DISPLAYCONFIG_RATIONAL> signal_rate;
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

struct DisplaySignal {
  DISPLAYCONFIG_RATIONAL rate;
  LUID adapter;
  UINT32 target;
};

inline bool SameTarget(const DisplaySignal& a, const DisplaySignal& b) {
  return a.adapter.HighPart == b.adapter.HighPart &&
         a.adapter.LowPart == b.adapter.LowPart && a.target == b.target;
}

// CCD names the same desktop source as MONITORINFOEX. If that source
// drives multiple targets (clone mode), don't choose a target arbitrarily.
inline std::optional<DisplaySignal> ReadSignal(
    const wchar_t* device) {
  constexpr UINT32 flags = QDC_ONLY_ACTIVE_PATHS;
  for (int attempt = 0; attempt < 3; ++attempt) {
    UINT32 path_count = 0, mode_count = 0;
    if (GetDisplayConfigBufferSizes(flags, &path_count, &mode_count) !=
            ERROR_SUCCESS ||
        path_count == 0 || mode_count == 0 || path_count > 4096 ||
        mode_count > 8192) {
      return std::nullopt;
    }
    std::vector<DISPLAYCONFIG_PATH_INFO> paths(path_count);
    std::vector<DISPLAYCONFIG_MODE_INFO> modes(mode_count);
    const LONG status = QueryDisplayConfig(flags, &path_count, paths.data(),
                                           &mode_count, modes.data(), nullptr);
    if (status == ERROR_INSUFFICIENT_BUFFER) continue;
    if (status != ERROR_SUCCESS) return std::nullopt;

    const DISPLAYCONFIG_PATH_TARGET_INFO* target = nullptr;
    for (UINT32 i = 0; i < path_count; ++i) {
      const auto& path = paths[i];
      DISPLAYCONFIG_SOURCE_DEVICE_NAME source{};
      source.header.type = DISPLAYCONFIG_DEVICE_INFO_GET_SOURCE_NAME;
      source.header.size = static_cast<UINT32>(sizeof(source));
      source.header.adapterId = path.sourceInfo.adapterId;
      source.header.id = path.sourceInfo.id;
      if (DisplayConfigGetDeviceInfo(&source.header) != ERROR_SUCCESS) {
        return std::nullopt;
      }
      if (std::wcscmp(device, source.viewGdiDeviceName) != 0) continue;
      if (target) return std::nullopt;
      target = &path.targetInfo;
    }

    // No virtual-mode flag was requested, so this is the full modeInfoIdx.
    if (!target || !target->targetAvailable ||
        target->modeInfoIdx >= mode_count) {
      return std::nullopt;
    }
    const auto& mode = modes[target->modeInfoIdx];
    if (mode.infoType != DISPLAYCONFIG_MODE_INFO_TYPE_TARGET ||
        mode.id != target->id ||
        mode.adapterId.HighPart != target->adapterId.HighPart ||
        mode.adapterId.LowPart != target->adapterId.LowPart) {
      return std::nullopt;
    }
    const auto rate = mode.targetMode.targetVideoSignalInfo.vSyncFreq;
    if (rate.Numerator == 0 || rate.Denominator == 0) return std::nullopt;
    return DisplaySignal{rate, target->adapterId, target->id};
  }
  return std::nullopt;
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
                            {}, std::nullopt};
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

  if (finished && (current.dmDisplayFlags & DM_INTERLACED) == 0) {
    const auto signal = ReadSignal(info.szDevice);
    if (signal) result.signal_rate = signal->rate;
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
