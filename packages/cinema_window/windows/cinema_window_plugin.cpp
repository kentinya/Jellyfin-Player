#include "include/cinema_window/cinema_window_plugin_c_api.h"

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/standard_method_codec.h>
#include <memory>

#include "native_display_modes.h"
#include "native_fullscreen.h"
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
          if (method != "isFullScreen" && method != "setFullScreen" &&
              method != "setForeground" && method != "hideToTray" &&
              method != "readDisplayModes") {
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
          if (method == "readDisplayModes") {
            const auto snapshot = cinema::ReadDisplayModes(hwnd);
            if (!snapshot) {
              result->Error("display_unavailable", "Cannot read display modes");
              return;
            }
            flutter::EncodableList rates;
            for (const auto hz : snapshot->other_rates) rates.emplace_back(hz);
            using Value = flutter::EncodableValue;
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
          const bool* target = call.arguments()
                                   ? std::get_if<bool>(call.arguments())
                                   : nullptr;
          if (!target) {
            result->Error("invalid_argument", "Expected a boolean");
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
