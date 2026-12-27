#include "include/cinema_window/cinema_window_plugin_c_api.h"

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/standard_method_codec.h>
#include <memory>

#include "native_display_modes.h"
#include "native_fullscreen.h"
#include "native_playback_metrics.h"
#include "native_refresh_trial.h"
#include "native_tray.h"

namespace {

class CinemaWindowPlugin : public flutter::Plugin {
 public:
  explicit CinemaWindowPlugin(flutter::PluginRegistrarWindows* registrar)
      : registrar_(registrar),
        channel_(std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
            registrar->messenger(), "jellyfin_cinema/native_window",
            &flutter::StandardMethodCodec::GetInstance())) {
    channel_->SetMethodCallHandler(
        [this](const auto& call, auto result) {
          const auto method = call.method_name();
          using Value = flutter::EncodableValue;
          if (method == "finishFullScreenTransition") {
            state_.FinishPreview();
            result->Success();
            return;
          }
          if (method == "readPlaybackMetrics") {
            const auto snapshot = metrics_.ReadLatest();
            flutter::EncodableMap readings;
            if (snapshot.cpu_percent) {
              readings.emplace(Value("cpuPercent"), Value(*snapshot.cpu_percent));
            }
            if (snapshot.gpu_percent) {
              readings.emplace(Value("gpuPercent"), Value(*snapshot.gpu_percent));
            }
            result->Success(Value(readings));
            return;
          }
          if (method == "displayTrialStatus" || method == "restoreDisplayTrial") {
            result->Success(Value(method == "displayTrialStatus"
                                      ? trial_.status()
                                      : trial_.Restore()));
            return;
          }
          if (method != "isFullScreen" && method != "setFullScreen" &&
              method != "animateFullScreen" &&
              method != "setForeground" && method != "hideToTray" &&
              method != "readDisplayModes" && method != "beginDisplayTrial") {
            result->NotImplemented();
            return;
          }
          auto* view = registrar_->GetView();
          HWND hwnd = view ? GetAncestor(view->GetNativeWindow(), GA_ROOT)
                           : nullptr;
          if (!hwnd || !IsWindow(hwnd)) {
            result->Error("window_unavailable", "Flutter root HWND unavailable");
            return;
          }
          if (method == "beginDisplayTrial") {
            const auto* args = call.arguments()
                                   ? std::get_if<flutter::EncodableMap>(call.arguments())
                                   : nullptr;
            auto read_int = [args](const char* key) -> int32_t {
              if (!args) return 0;
              const auto it = args->find(Value(key));
              if (it == args->end()) return 0;
              const auto* value = std::get_if<int32_t>(&it->second);
              return value ? *value : 0;
            };
            result->Success(Value(trial_.Begin(hwnd, read_int("width"),
                read_int("height"), read_int("currentHz"), read_int("targetHz"))));
            return;
          }
          if (method == "readDisplayModes") {
            const auto snapshot = cinema::ReadDisplayModes(hwnd);
            if (!snapshot) {
              result->Error("display_unavailable", "Cannot read display modes");
              return;
            }
            flutter::EncodableList rates;
            for (const auto hz : snapshot->other_rates) rates.emplace_back(hz);
            flutter::EncodableMap readings{
                {Value("width"), Value(snapshot->width)},
                {Value("height"), Value(snapshot->height)},
                {Value("currentHz"), Value(snapshot->current_hz)},
                {Value("otherHz"), Value(rates)},
            };
            if (snapshot->signal_rate) {
              readings.emplace(Value("rateNumerator"),
                               Value(static_cast<int64_t>(snapshot->signal_rate->Numerator)));
              readings.emplace(Value("rateDenominator"),
                               Value(static_cast<int64_t>(snapshot->signal_rate->Denominator)));
            }
            result->Success(Value(readings));
            return;
          }
          if (method == "hideToTray") {
            if (tray_.Hide(hwnd, [this]() {
                  channel_->InvokeMethod("trayExit",
                                         std::make_unique<flutter::EncodableValue>());
                })) {
              result->Success();
            } else {
              result->Error("tray_unavailable", "Notification area unavailable");
            }
            return;
          }
          if (method == "isFullScreen") {
            result->Success(flutter::EncodableValue(state_.IsFullscreen(hwnd)));
            return;
          }
          const auto* arguments = call.arguments();
          const bool* target = arguments ? std::get_if<bool>(arguments) : nullptr;
          bool native_video = false;
          if (method == "animateFullScreen" && arguments) {
            if (const auto* flags =
                    std::get_if<flutter::EncodableMap>(arguments)) {
              const auto requested = flags->find(Value("target"));
              if (requested != flags->end()) {
                target = std::get_if<bool>(&requested->second);
              }
              const auto surface = flags->find(Value("nativeVideo"));
              native_video = surface != flags->end() &&
                             std::get_if<bool>(&surface->second) &&
                             std::get<bool>(surface->second);
            }
          }
          if (!target) {
            result->Error("invalid_argument", "Expected a boolean");
            return;
          }
          if (method == "animateFullScreen") {
            auto reply = std::shared_ptr<flutter::MethodResult<Value>>(
                std::move(result));
            state_.AnimateFullscreen(
                hwnd, *target,
                [reply](bool ok) {
                  if (ok) {
                    reply->Success();
                  } else {
                    reply->Error("window_transition_failed",
                                 "Native window geometry transition failed");
                  }
                },
                true, native_video);
            return;
          }
          const bool ok = method == "setFullScreen"
                              ? state_.SetFullscreen(hwnd, *target)
                              : state_.SetForeground(hwnd, *target);
          if (ok) {
            result->Success();
          } else {
            result->Error("window_transition_failed",
                          "Native window geometry or style transition failed");
          }
        });
  }

 private:
  flutter::PluginRegistrarWindows* registrar_;
  cinema::NativeFullscreen state_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  cinema::NativeTray tray_;
  cinema::NativeRefreshTrial trial_;
  cinema::PlaybackMetricsSampler metrics_;
};

}  // namespace

void CinemaWindowPluginCApiRegisterWithRegistrar(
    FlutterDesktopPluginRegistrarRef registrar) {
  auto* windows_registrar =
      flutter::PluginRegistrarManager::GetInstance()
          ->GetRegistrar<flutter::PluginRegistrarWindows>(registrar);
  windows_registrar->AddPlugin(
      std::make_unique<CinemaWindowPlugin>(windows_registrar));
}
