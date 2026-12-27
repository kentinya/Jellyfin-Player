#ifndef CINEMA_NATIVE_FULLSCREEN_PREVIEW_H_
#define CINEMA_NATIVE_FULLSCREEN_PREVIEW_H_

#include <windows.h>
#include <dwmapi.h>

#include <cstdint>
#include <cwchar>

namespace cinema {

inline bool FullscreenClientBounds(HWND window, RECT* bounds) {
  POINT origin{};
  if (!GetClientRect(window, bounds) || !ClientToScreen(window, &origin) ||
      IsRectEmpty(bounds)) {
    return false;
  }
  OffsetRect(bounds, origin.x, origin.y);
  return true;
}

// Resize a lightweight compositor preview, not the Flutter or mpv render
// surfaces. DWM keeps composing its sources while they are cloaked; nothing
// is captured from the desktop or saved to disk.
class FullscreenPreview {
 public:
  FullscreenPreview() = default;
  FullscreenPreview(const FullscreenPreview&) = delete;
  FullscreenPreview& operator=(const FullscreenPreview&) = delete;
  ~FullscreenPreview() { Reset(); }

  bool active() const { return window_ != nullptr; }

  bool Begin(HWND owner, bool native_video, const RECT& bounds) {
    if (active() || GetForegroundWindow() != owner || !CanCloak(owner)) {
      return false;
    }
    const HWND source = native_video ? VideoHostBehind(owner) : owner;
    if (!source || (source != owner && !CanCloak(source))) return false;
    const auto instance = GetModuleHandleW(nullptr);
    if (!RegisterPreviewClass(instance)) return false;
    window_ = CreateWindowExW(
        WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TRANSPARENT,
        ClassName(), L"", WS_POPUP, bounds.left, bounds.top,
        bounds.right - bounds.left, bounds.bottom - bounds.top, nullptr,
        nullptr, instance, this);
    if (!window_) return false;

    constexpr BOOL disable_transitions = TRUE;
    constexpr DWM_WINDOW_CORNER_PREFERENCE square = DWMWCP_DONOTROUND;
    DwmSetWindowAttribute(window_, DWMWA_TRANSITIONS_FORCEDISABLED,
                          &disable_transitions, sizeof(disable_transitions));
    DwmSetWindowAttribute(window_, DWMWA_WINDOW_CORNER_PREFERENCE, &square,
                          sizeof(square));
    SIZE thumbnail_size{};
    RECT source_bounds{};
    if (FAILED(DwmRegisterThumbnail(window_, source, &thumbnail_)) ||
        FAILED(DwmQueryThumbnailSourceSize(thumbnail_, &thumbnail_size)) ||
        thumbnail_size.cx <= 0 || thumbnail_size.cy <= 0 ||
        !FullscreenClientBounds(source, &source_bounds)) {
      Reset();
      return false;
    }
    source_size_ = {source_bounds.right - source_bounds.left,
                    source_bounds.bottom - source_bounds.top};
    if (!Place(bounds, true)) {
      Reset();
      return false;
    }

    // Make the preview visible before making either render surface invisible.
    // Synchronize only at this handoff, never on the animation frames.
    if (FAILED(DwmFlush())) {
      Reset();
      return false;
    }
    if (source != owner) {
      if (!Cloak(source, TRUE)) {
        Reset();
        return false;
      }
      video_ = source;
    }
    if (!Cloak(owner, TRUE)) {
      Reset();
      return false;
    }
    owner_ = owner;
    source_ = source;
    return true;
  }

  bool Place(const RECT& bounds, bool show = false) {
    const LONG width = bounds.right - bounds.left;
    const LONG height = bounds.bottom - bounds.top;
    if (!active() || width <= 0 || height <= 0) return false;
    DWM_THUMBNAIL_PROPERTIES properties{};
    properties.dwFlags = DWM_TNP_RECTDESTINATION | DWM_TNP_VISIBLE |
                         DWM_TNP_SOURCECLIENTAREAONLY | DWM_TNP_OPACITY;
    // Keep the picture's aspect ratio when the window and screen differ.
    const auto fit_width = height * int64_t{source_size_.cx} / source_size_.cy;
    if (fit_width > 0 && fit_width < width) {
      const auto inset = static_cast<LONG>((width - fit_width) / 2);
      properties.rcDestination =
          {inset, 0, inset + static_cast<LONG>(fit_width), height};
    } else {
      const auto fitted = width * int64_t{source_size_.cy} / source_size_.cx;
      const auto fit_height =
          fitted > 0 && fitted < height ? static_cast<LONG>(fitted) : height;
      const LONG inset = (height - fit_height) / 2;
      properties.rcDestination = {0, inset, width, inset + fit_height};
    }
    properties.fVisible = TRUE;
    properties.fSourceClientAreaOnly = TRUE;
    properties.opacity = 255;
    return SUCCEEDED(DwmUpdateThumbnailProperties(thumbnail_, &properties)) &&
           SetWindowPos(window_, HWND_TOPMOST, bounds.left, bounds.top, width,
                        height, SWP_NOACTIVATE | SWP_NOOWNERZORDER |
                                    SWP_NOSENDCHANGING | SWP_DEFERERASE |
                                    (show ? SWP_SHOWWINDOW : SWP_NOZORDER));
  }

  void FreezeAtHandoff() {
    // Keep the last preview frame stable while the real window reapplies
    // its frame style, resizes and paints its final chrome.
    constexpr BOOL freeze = TRUE;
    if (source_) {
      frozen_ = SUCCEEDED(DwmSetWindowAttribute(
          source_, DWMWA_FREEZE_REPRESENTATION, &freeze, sizeof(freeze)));
    }
  }

  // Normally Dart releases this after the final layout. Never leave the real
  // windows hidden if Flutter is closing, stalled, or already disposed.
  void AwaitFinalFrame() {
    if (window_ && !SetTimer(window_, kReleaseTimer, 150, nullptr)) Reset();
  }

  void Reset() {
    if (frozen_ && IsWindow(source_)) {
      constexpr BOOL freeze = FALSE;
      DwmSetWindowAttribute(source_, DWMWA_FREEZE_REPRESENTATION, &freeze,
                            sizeof(freeze));
    }
    frozen_ = false;
    source_ = nullptr;
    if (video_ && IsWindow(video_)) Cloak(video_, FALSE);
    if (owner_ && IsWindow(owner_)) Cloak(owner_, FALSE);
    video_ = owner_ = nullptr;
    if (window_) ShowWindow(window_, SW_HIDE);
    if (thumbnail_) DwmUnregisterThumbnail(thumbnail_);
    thumbnail_ = nullptr;
    if (window_) DestroyWindow(window_);
    window_ = nullptr;
  }

 private:
  static constexpr UINT_PTR kReleaseTimer = 1;
  static const wchar_t* ClassName() { return L"CinemaFullscreenPreview"; }

  static bool RegisterPreviewClass(HINSTANCE instance) {
    static const bool registered = [instance] {
      WNDCLASSW cls{};
      cls.hInstance = instance;
      cls.lpszClassName = ClassName();
      cls.lpfnWndProc = &PreviewProc;
      cls.hbrBackground = static_cast<HBRUSH>(GetStockObject(BLACK_BRUSH));
      return RegisterClassW(&cls) != 0 ||
             GetLastError() == ERROR_CLASS_ALREADY_EXISTS;
    }();
    return registered;
  }

  static LRESULT CALLBACK PreviewProc(HWND window, UINT msg, WPARAM wp,
                                       LPARAM lp) {
    if (msg == WM_NCCREATE) {
      const auto* create = reinterpret_cast<const CREATESTRUCTW*>(lp);
      SetWindowLongPtrW(window, GWLP_USERDATA,
                        reinterpret_cast<LONG_PTR>(create->lpCreateParams));
    }
    if (msg == WM_TIMER && wp == kReleaseTimer) {
      auto* self = reinterpret_cast<FullscreenPreview*>(
          GetWindowLongPtrW(window, GWLP_USERDATA));
      if (self) self->Reset();
      return 0;
    }
    if (msg == WM_NCHITTEST) return HTTRANSPARENT;
    if (msg == WM_MOUSEACTIVATE) return MA_NOACTIVATE;
    return DefWindowProcW(window, msg, wp, lp);
  }

  static bool CanCloak(HWND window) {
    DWORD state = 0;
    return SUCCEEDED(DwmGetWindowAttribute(window, DWMWA_CLOAKED, &state,
                                            sizeof(state))) &&
           state == 0;
  }

  static bool Cloak(HWND window, BOOL hidden) {
    return SUCCEEDED(
        DwmSetWindowAttribute(window, DWMWA_CLOAK, &hidden, sizeof(hidden)));
  }

  static HWND VideoHostBehind(HWND owner) {
    // media_kit_hdr 0.1.0 places its separate video HWND immediately below
    // this owner. Only use that sibling if the thread, process, class and
    // screen rectangle all match. Never search or thumbnail other apps.
    const HWND host = GetWindow(owner, GW_HWNDNEXT);
    if (!host || !IsWindowVisible(host)) return nullptr;
    DWORD process = 0;
    if (GetWindowThreadProcessId(host, &process) != GetCurrentThreadId() ||
        process != GetCurrentProcessId()) {
      return nullptr;
    }
    wchar_t name[48]{};
    if (!GetClassNameW(host, name, 48) ||
        std::wcscmp(name, L"MEDIA_KIT_HDR_HOST_WINDOW") != 0) {
      return nullptr;
    }
    RECT client{}, actual{};
    if (!FullscreenClientBounds(owner, &client) || !GetWindowRect(host, &actual)) {
      return nullptr;
    }
    return EqualRect(&client, &actual) ? host : nullptr;
  }

  HWND window_ = nullptr;
  HWND owner_ = nullptr;
  HWND video_ = nullptr;
  HWND source_ = nullptr;
  HTHUMBNAIL thumbnail_ = nullptr;
  SIZE source_size_{};
  bool frozen_ = false;
};

}  // namespace cinema
#endif
