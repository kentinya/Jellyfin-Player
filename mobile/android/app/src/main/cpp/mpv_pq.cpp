// SPDX-License-Identifier: GPL-3.0-only
#include <jni.h>
#include <EGL/egl.h>
#include <GLES3/gl3.h>
#include <dlfcn.h>
#include <cstdint>

// Stable libmpv render ABI; resolve against the same packaged libmpv that
// created the player handle. No second decoder or bundled mpv instance.
struct mpv_handle;
struct mpv_render_context;
struct RenderParam { int type; void* data; };
struct GlInit { void* (*get_proc_address)(void*, const char*); void* context; };
struct GlFbo { int fbo, w, h, internal_format; };

namespace {
constexpr int kEnd = 0, kApiType = 1, kGlInit = 2, kGlFbo = 3, kFlipY = 4, kRenderer = 23;
constexpr uint64_t kNewFrame = 1;
struct Api {
    void* library = dlopen("libmpv.so", RTLD_NOW | RTLD_LOCAL);
    int (*create)(mpv_render_context**, mpv_handle*, RenderParam*) = load<decltype(create)>("mpv_render_context_create");
    uint64_t (*update)(mpv_render_context*) = load<decltype(update)>("mpv_render_context_update");
    int (*render)(mpv_render_context*, RenderParam*) = load<decltype(render)>("mpv_render_context_render");
    void (*free)(mpv_render_context*) = load<decltype(free)>("mpv_render_context_free");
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
    RenderParam args[]{{kGlFbo, &output}, {kFlipY, &flip}, {kEnd, nullptr}};
    return api().render(context, args) < 0 ? -1 : 1;
}
extern "C" JNIEXPORT void JNICALL BIND(freeRender)(JNIEnv*, jobject, jlong render) {
    if (render) api().free(reinterpret_cast<mpv_render_context*>(render));
}
