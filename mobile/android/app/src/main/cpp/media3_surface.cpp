// SPDX-License-Identifier: GPL-3.0-only
#include <android/data_space.h>
#include <android/hardware_buffer.h>
#include <android/native_window_jni.h>
#include <dlfcn.h>

extern "C" JNIEXPORT jint JNICALL
Java_app_jellyfincinema_jellyfin_1cinema_1mobile_Media3SoftwareVideo_readHdrSurfaceDataSpace(
    JNIEnv* env, jobject, jobject surface) {
    // Keep the bridge loadable on Android versions older than API 28.
    using ReadDataSpace = int32_t (*)(ANativeWindow*);
    static const auto readDataSpace = [] {
        void* library = dlopen("libnativewindow.so", RTLD_NOW | RTLD_LOCAL);
        return library ? reinterpret_cast<ReadDataSpace>(
            dlsym(library, "ANativeWindow_getBuffersDataSpace")) : nullptr;
    }();
    if (!surface || !readDataSpace) return ADATASPACE_UNKNOWN;

    ANativeWindow* window = ANativeWindow_fromSurface(env, surface);
    if (!window) return ADATASPACE_UNKNOWN;
    const int32_t format = ANativeWindow_getFormat(window);
    const int32_t dataSpace = readDataSpace(window);
    ANativeWindow_release(window);

    if (format != AHARDWAREBUFFER_FORMAT_YCbCr_P010 || dataSpace < 0 ||
        (dataSpace & ADATASPACE_STANDARD_MASK) != ADATASPACE_STANDARD_BT2020) {
        return ADATASPACE_UNKNOWN;
    }
    switch (dataSpace & ADATASPACE_TRANSFER_MASK) {
        case ADATASPACE_TRANSFER_ST2084: return ADATASPACE_BT2020_PQ;
        case ADATASPACE_TRANSFER_HLG: return ADATASPACE_BT2020_HLG;
        default: return ADATASPACE_UNKNOWN;
    }
}
