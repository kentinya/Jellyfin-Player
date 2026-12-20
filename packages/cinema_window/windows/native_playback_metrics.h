#ifndef FLUTTER_PLUGIN_CINEMA_WINDOW_NATIVE_PLAYBACK_METRICS_H_
#define FLUTTER_PLUGIN_CINEMA_WINDOW_NATIVE_PLAYBACK_METRICS_H_

#include <windows.h>
#include <pdh.h>
#include <pdhmsg.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstddef>
#include <future>
#include <map>
#include <optional>
#include <string>
#include <vector>

namespace cinema {

struct PlaybackMetrics {
  std::optional<double> cpu_percent;
  std::optional<double> gpu_percent;
};

// Each process has an instance for a given physical GPU engine. Add the
// workloads on the same engine, not across unrelated 3D/copy/decode engines,
// then report the busiest engine across all adapters (Task Manager style).
class PlaybackMetricsSampler {
 public:
  ~PlaybackMetricsSampler() {
    if (pending_.valid()) pending_.wait();
    if (query_) PdhCloseQuery(query_);
  }

  // This method is called only while the diagnostic panel is open. Windows
  // counter queries run off the UI thread; the first tick primes them.
  PlaybackMetrics ReadLatest() {
    if (pending_.valid() &&
        pending_.wait_for(std::chrono::milliseconds(0)) ==
            std::future_status::ready) {
      try {
        latest_ = pending_.get();
      } catch (...) {
        latest_ = {};
      }
    }
    const auto now = std::chrono::steady_clock::now();
    if (now - launched_ > std::chrono::seconds(3)) latest_ = {};
    if (!pending_.valid()) {
      launched_ = now;
      pending_ = std::async(std::launch::async, [this]() { return Collect(); });
    }
    return latest_;
  }

 private:
  static bool Valid(const PDH_FMT_COUNTERVALUE& sample) {
    return (sample.CStatus == PDH_CSTATUS_VALID_DATA ||
            sample.CStatus == PDH_CSTATUS_NEW_DATA) &&
           std::isfinite(sample.doubleValue) && sample.doubleValue >= 0;
  }

  void Open() {
    if (PdhOpenQueryW(nullptr, 0, &query_) != ERROR_SUCCESS) return;
    if (PdhAddEnglishCounterW(
            query_, L"\\Processor Information(_Total)\\% Processor Time", 0,
            &cpu_) != ERROR_SUCCESS) {
      cpu_ = nullptr;
      if (PdhAddEnglishCounterW(query_, L"\\Processor(_Total)\\% Processor Time",
                                0, &cpu_) != ERROR_SUCCESS) {
        cpu_ = nullptr;
      }
    }
    // A wildcard array tracks instances even when a decoder or process starts
    // after the initial collection. English paths work on localized Windows.
    if (PdhAddEnglishCounterW(query_, L"\\GPU Engine(*)\\Utilization Percentage",
                              0, &gpu_) != ERROR_SUCCESS) {
      gpu_ = nullptr;
    }
  }

  std::optional<double> BusiestGpuEngine() const {
    if (!gpu_) return std::nullopt;
    DWORD size = 0;
    DWORD count = 0;
    if (PdhGetFormattedCounterArrayW(gpu_, PDH_FMT_DOUBLE | PDH_FMT_NOCAP100,
                                     &size, &count, nullptr) != PDH_MORE_DATA ||
        size == 0 || size > 4 * 1024 * 1024) {
      return std::nullopt;
    }
    std::vector<std::max_align_t> buffer(
        (static_cast<size_t>(size) + sizeof(std::max_align_t) - 1) /
        sizeof(std::max_align_t));
    auto* items = reinterpret_cast<PDH_FMT_COUNTERVALUE_ITEM_W*>(buffer.data());
    if (PdhGetFormattedCounterArrayW(gpu_, PDH_FMT_DOUBLE | PDH_FMT_NOCAP100,
                                     &size, &count, items) != ERROR_SUCCESS) {
      return std::nullopt;
    }
    std::map<std::wstring, double> engine_load;
    for (DWORD i = 0; i < count; ++i) {
      if (!items[i].szName || !Valid(items[i].FmtValue)) continue;
      const std::wstring name(items[i].szName);
      const auto luid = name.find(L"_luid_");
      if (name.rfind(L"pid_", 0) != 0 || luid == std::wstring::npos ||
          name.find(L"_eng_", luid) == std::wstring::npos) {
        continue;
      }
      engine_load[name.substr(luid)] += items[i].FmtValue.doubleValue;
    }
    std::optional<double> busiest;
    for (const auto& entry : engine_load) {
      busiest = (std::max)(busiest.value_or(0.0),
                           (std::min)(entry.second, 100.0));
    }
    return busiest;
  }

  PlaybackMetrics Collect() {
    const auto now = std::chrono::steady_clock::now();
    if (query_ && now - collected_ > std::chrono::seconds(3)) {
      PdhCloseQuery(query_);
      query_ = nullptr;
      cpu_ = nullptr;
      gpu_ = nullptr;
    }
    collected_ = now;
    if (!query_) Open();
    if (!query_ || PdhCollectQueryData(query_) != ERROR_SUCCESS) return {};
    PlaybackMetrics snapshot;
    PDH_FMT_COUNTERVALUE cpu_sample{};
    if (cpu_ && PdhGetFormattedCounterValue(cpu_, PDH_FMT_DOUBLE, nullptr,
                                            &cpu_sample) == ERROR_SUCCESS &&
        Valid(cpu_sample)) {
      snapshot.cpu_percent = (std::min)(cpu_sample.doubleValue, 100.0);
    }
    snapshot.gpu_percent = BusiestGpuEngine();
    return snapshot;
  }

  PDH_HQUERY query_ = nullptr;
  PDH_HCOUNTER cpu_ = nullptr;
  PDH_HCOUNTER gpu_ = nullptr;
  std::future<PlaybackMetrics> pending_;
  PlaybackMetrics latest_;
  std::chrono::steady_clock::time_point launched_{};
  std::chrono::steady_clock::time_point collected_{};
};

}  // namespace cinema

#endif
