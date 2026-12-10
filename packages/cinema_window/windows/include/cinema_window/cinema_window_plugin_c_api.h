#ifndef FLUTTER_PLUGIN_CINEMA_WINDOW_PLUGIN_C_API_H_
#define FLUTTER_PLUGIN_CINEMA_WINDOW_PLUGIN_C_API_H_

#include <flutter_plugin_registrar.h>

#ifdef FLUTTER_PLUGIN_IMPL
#define CINEMA_WINDOW_EXPORT __declspec(dllexport)
#else
#define CINEMA_WINDOW_EXPORT __declspec(dllimport)
#endif

#ifdef __cplusplus
extern "C" {
#endif
CINEMA_WINDOW_EXPORT void CinemaWindowPluginCApiRegisterWithRegistrar(
    FlutterDesktopPluginRegistrarRef registrar);
#ifdef __cplusplus
}
#endif
#endif
