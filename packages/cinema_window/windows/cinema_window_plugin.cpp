#include "include/cinema_window/cinema_window_plugin_c_api.h"

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/standard_method_codec.h>
#include <memory>

#include "native_fullscreen.h"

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
              method != "setForeground") {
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
