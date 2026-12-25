// SPDX-License-Identifier: GPL-3.0-only
#include <jni.h>
#include <android/log.h>
#include <EGL/egl.h>
#include <GLES3/gl3.h>
#include <dlfcn.h>
#include <cstdint>

// Stable libmpv render ABI; resolve against the same packaged libmpv that
// created the player handle. No second decoder or bundled mpv instance.
struct mpv_handle;
struct mpv_render_context;
struct MpvEvent { int id, error; uint64_t replyUserdata; void* data; };
struct MpvEndFile { int reason, error; };
struct RenderParam { int type; void* data; };
struct GlInit { void* (*get_proc_address)(void*, const char*); void* context; };
struct GlFbo { int fbo, w, h, internal_format; };

namespace {
constexpr int kEnd = 0, kApiType = 1, kGlInit = 2, kGlFbo = 3, kFlipY = 4;
constexpr int kBlockForTargetTime = 12, kRenderer = 23;
constexpr uint64_t kNewFrame = 1;
constexpr int kNoEvent = 0, kStartFile = 6, kEndFile = 7, kFileLoaded = 8;
struct Api {
    void* library = dlopen("libmpv.so", RTLD_NOW | RTLD_LOCAL);
    int (*create)(mpv_render_context**, mpv_handle*, RenderParam*) = load<decltype(create)>("mpv_render_context_create");
    uint64_t (*update)(mpv_render_context*) = load<decltype(update)>("mpv_render_context_update");
    int (*render)(mpv_render_context*, RenderParam*) = load<decltype(render)>("mpv_render_context_render");
    void (*reportSwap)(mpv_render_context*) =
        load<decltype(reportSwap)>("mpv_render_context_report_swap");
    void (*free)(mpv_render_context*) = load<decltype(free)>("mpv_render_context_free");
    mpv_handle* (*createWeakClient)(mpv_handle*, const char*) =
        load<decltype(createWeakClient)>("mpv_create_weak_client");
    MpvEvent* (*waitEvent)(mpv_handle*, double) = load<decltype(waitEvent)>("mpv_wait_event");
    void (*destroyClient)(mpv_handle*) = load<decltype(destroyClient)>("mpv_destroy");
    const char* (*errorString)(int) = load<decltype(errorString)>("mpv_error_string");
    template<class T> T load(const char* name) {
        return library ? reinterpret_cast<T>(dlsym(library, name)) : nullptr;
    }
    explicit operator bool() const { return create && update && render && free; }
};
const Api& api() { static const Api instance; return instance; }
void* glProc(void*, const char* name) {
    auto f = eglGetProcAddress(name);
    return f ? reinterpret_cast<void*>(f) : dlsym(RTLD_DEFAULT, name);
}
}

#define BIND(method) Java_app_jellyfincinema_jellyfin_1cinema_1mobile_MpvPqRenderer_##method
extern "C" JNIEXPORT jlong JNICALL BIND(createRender)(JNIEnv*, jobject, jlong player, jboolean gpuNext) {
    if (!player || !api()) return 0;
    char type[] = "opengl";
    char gpu[] = "gpu", next[] = "gpu-next";
    GlInit gl{glProc, nullptr};
    RenderParam args[]{{kApiType, type}, {kGlInit, &gl},
                       {kRenderer, gpuNext ? next : gpu}, {kEnd, nullptr}};
    mpv_render_context* context = nullptr;
    return api().create(&context, reinterpret_cast<mpv_handle*>(static_cast<uintptr_t>(player)), args) < 0
        ? 0 : reinterpret_cast<jlong>(context);
}
extern "C" JNIEXPORT jint JNICALL BIND(drawRender)(JNIEnv*, jobject, jlong render,
                                                  jint width, jint height, jint bitDepth) {
    if (!render || width <= 0 || height <= 0) return -1;
    auto* context = reinterpret_cast<mpv_render_context*>(render);
    if (!(api().update(context) & kNewFrame)) return 0;
    GlFbo output{0, width, height, bitDepth == 10 ? GL_RGB10_A2 : GL_RGBA8};
    int flip = 1;
    // Choreographer paces the render loop; don't spend its frame budget waiting for mpv's target time.
    int blockForTargetTime = 0;
    RenderParam args[]{{kGlFbo, &output}, {kFlipY, &flip},
                       {kBlockForTargetTime, &blockForTargetTime}, {kEnd, nullptr}};
    return api().render(context, args) < 0 ? -1 : 1;
}
extern "C" JNIEXPORT void JNICALL BIND(reportSwap)(JNIEnv*, jobject, jlong render) {
    if (render && api().reportSwap)
        api().reportSwap(reinterpret_cast<mpv_render_context*>(render));
}
extern "C" JNIEXPORT void JNICALL BIND(freeRender)(JNIEnv*, jobject, jlong render) {
    if (render) api().free(reinterpret_cast<mpv_render_context*>(render));
}

extern "C" JNIEXPORT jlong JNICALL BIND(createEventClient)(JNIEnv*, jobject, jlong player) {
    const auto& mpv = api();
    if (!player || !mpv.createWeakClient || !mpv.waitEvent || !mpv.destroyClient || !mpv.errorString) {
        return 0;
    }
    auto* client = mpv.createWeakClient(reinterpret_cast<mpv_handle*>(player), "cinema_diag");
    return reinterpret_cast<jlong>(client);
}

extern "C" JNIEXPORT void JNICALL BIND(logPlaybackEvents)(JNIEnv*, jobject, jlong handle) {
    const auto& mpv = api();
    auto* client = reinterpret_cast<mpv_handle*>(handle);
    if (!client) return;
    for (int i = 0; i < 32; ++i) {
        const auto* event = mpv.waitEvent(client, 0);
        if (!event || event->id == kNoEvent) break;
        if (event->id == kStartFile || event->id == kFileLoaded) {
            __android_log_print(ANDROID_LOG_INFO, "CinemaMpvSurface", "libmpv event=%s",
                event->id == kStartFile ? "START_FILE" : "FILE_LOADED");
        } else if (event->id == kEndFile && event->data) {
            const auto* end = static_cast<const MpvEndFile*>(event->data);
            __android_log_print(ANDROID_LOG_INFO, "CinemaMpvSurface",
                "libmpv event=END_FILE reason=%d error=%d (%s)",
                end->reason, end->error, mpv.errorString(end->error));
        }
    }
}

extern "C" JNIEXPORT void JNICALL BIND(freeEventClient)(JNIEnv*, jobject, jlong handle) {
    if (handle) api().destroyClient(reinterpret_cast<mpv_handle*>(handle));
}
