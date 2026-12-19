plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val surfacePreview = System.getenv("CINEMA_SURFACE_PREVIEW") == "true"

val releaseSigning = listOf(
    "ANDROID_KEYSTORE_PATH", "ANDROID_KEYSTORE_PASSWORD",
    "ANDROID_KEY_ALIAS", "ANDROID_KEY_PASSWORD",
).associateWith(System::getenv)
val hasReleaseSigning = releaseSigning.values.all { !it.isNullOrBlank() }
require(hasReleaseSigning || releaseSigning.values.all { it.isNullOrBlank() }) {
    "Android release signing requires the keystore path, passwords and alias together"
}

android {
    namespace = "app.jellyfincinema.jellyfin_cinema_mobile"
    compileSdk = if (System.getenv("CINEMA_MEDIA3_RC") == "true") 37 else flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "app.jellyfincinema.jellyfin_cinema_mobile"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = maxOf(23, flutter.minSdkVersion)
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    sourceSets.named("main") {
        jniLibs.srcDir("../../build/media3-audio/jniLibs")
        assets.srcDir("../../build/media3-audio/assets")
        java.srcDir("../../build/media3-extensions/java")
        jniLibs.srcDir("../../build/media3-extensions/jniLibs")
        assets.srcDir("../../build/media3-extensions/assets")
    }

    externalNativeBuild {
        cmake { path = file("src/main/cpp/CMakeLists.txt") }
    }

    buildFeatures {
        resValues = true
    }

    packaging {
        // Preserve the inspected ELF bytes so the installed binaries can be
        // matched directly to the pinned source/recipes in release checks.
        jniLibs.keepDebugSymbols += setOf(
            "**/libmpv.so", "**/libmediakitandroidhelper.so", "**/libffmpegJNI.so",
            "**/libdav1dJNI.so", "**/libvpx.so", "**/libvpxV2JNI.so",
            "**/libflacJNI.so", "**/libopusV2JNI.so", "**/libiamfJNI.so",
        )
    }

    signingConfigs {
        if (hasReleaseSigning) create("production") {
            storeFile = file(releaseSigning.getValue("ANDROID_KEYSTORE_PATH")!!)
            storePassword = releaseSigning.getValue("ANDROID_KEYSTORE_PASSWORD")
            keyAlias = releaseSigning.getValue("ANDROID_KEY_ALIAS")
            keyPassword = releaseSigning.getValue("ANDROID_KEY_PASSWORD")
        }
    }

    buildTypes {
        debug {
            resValue("string", "cinema_app_label", "Jellyfin Cinema 预览")
        }
        release {
            proguardFile("proguard-rules.pro")
            // Keep the installed preview intact. The separate stable package
            // upgrades only with this same release key.
            applicationIdSuffix = if (surfacePreview) ".surfacepreview" else ".stable"
            resValue("string", "cinema_app_label",
                if (surfacePreview) "Jellyfin Cinema 直出预览" else "Jellyfin Cinema")
            if (hasReleaseSigning) signingConfig = signingConfigs.getByName("production")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    val media3Version = if (System.getenv("CINEMA_MEDIA3_RC") == "true") "1.12.0-rc01" else "1.11.1"
    implementation("androidx.media3:media3-exoplayer:$media3Version")
    implementation("androidx.media3:media3-exoplayer-hls:$media3Version")
    implementation("androidx.media3:media3-decoder:$media3Version")
    if (surfacePreview && System.getenv("CINEMA_MEDIA3_RC") == "true") {
        implementation("androidx.media3:media3-extractor:$media3Version")
        implementation(fileTree("../../build/media3-extensions/jars") {
            include("*.jar")
        })
        compileOnly("com.google.errorprone:error_prone_annotations:2.41.0")
    }
    compileOnly("org.checkerframework:checker-qual:3.13.0")
    compileOnly("org.jspecify:jspecify:1.0.0")
    implementation("androidx.media3:media3-ui:$media3Version")
    implementation("androidx.media3:media3-datasource-okhttp:$media3Version")
}

flutter {
    source = "../.."
}
