import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    id("com.google.gms.google-services")
    id("dev.flutter.flutter-gradle-plugin")
}

// RELEASE SIGNING
//
// Android only installs an update over an app signed with the SAME key, so the
// key CI signs with is the identity of the app for as long as it is installed.
// It is read from android/key.properties (local builds) or from environment
// variables (CI, which writes the keystore from a secret):
//
//   storeFile / ANDROID_KEYSTORE_PATH       path to the .jks
//   storePassword / ANDROID_KEYSTORE_PASSWORD
//   keyAlias / ANDROID_KEY_ALIAS
//   keyPassword / ANDROID_KEY_PASSWORD
//
// With none of them a local 'flutter build apk --release' still works, signed
// with the debug key. CI sets REQUIRE_RELEASE_SIGNING=true so that it can never
// publish an update signed with a key the installed app will reject.
val keyProperties = Properties().apply {
    val file = rootProject.file("key.properties")
    if (file.exists()) FileInputStream(file).use { load(it) }
}

fun signingValue(property: String, env: String): String? =
    (keyProperties.getProperty(property) ?: System.getenv(env))?.takeIf { it.isNotBlank() }

android {
    namespace = "com.example.music_streaming_app"
    compileSdk = 36
    // Pinned (it is also Flutter 3.47's default) because the vendored just_audio
    // plugin builds libminemix.so with the same NDK; the app and that module must
    // not drift apart. Needs CMake 3.22.1 in the SDK as well.
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_1_8
        targetCompatibility = JavaVersion.VERSION_1_8
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_1_8.toString()
    }

    defaultConfig {
        applicationId = "com.example.music_streaming_app"
        minSdk = flutter.minSdkVersion
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        // ONNX Runtime ships its own .so for four ABIs (36 + 26 + 43 + 45 MB, stored uncompressed and
        // 16 KB aligned in the APK), and the Flutter plugin's ABI list is always arm, arm64 and x64, even
        // for `flutter build apk --target-platform android-arm64`. Follow that switch here, so the arm64
        // APK carries the arm64 runtime and nothing else. (A build with no target-platform keeps all three.)
        val wanted = (project.findProperty("target-platform") as String?)
            ?.split(",")
            ?.mapNotNull {
                when (it.trim()) {
                    "android-arm" -> "armeabi-v7a"
                    "android-arm64" -> "arm64-v8a"
                    "android-x64" -> "x86_64"
                    else -> null
                }
            }
            .orEmpty()
        // (With --split-per-abi the Flutter plugin splits by ABI itself; abiFilters would conflict with that.)
        val splitPerAbi = project.findProperty("split-per-abi")?.toString()?.toBoolean() ?: false
        if (wanted.isNotEmpty() && !splitPerAbi) {
            ndk {
                // The Flutter plugin has set its own list (arm, arm64, x64) by now; this narrows it.
                abiFilters.clear()
                abiFilters.addAll(wanted)
            }
        }
    }

    signingConfigs {
        create("release") {
            val path = signingValue("storeFile", "ANDROID_KEYSTORE_PATH")
            if (path != null) {
                storeFile = file(path)
                storePassword = signingValue("storePassword", "ANDROID_KEYSTORE_PASSWORD")
                keyAlias = signingValue("keyAlias", "ANDROID_KEY_ALIAS")
                keyPassword = signingValue("keyPassword", "ANDROID_KEY_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            val release = signingConfigs.getByName("release")
            signingConfig = if (release.storeFile != null) {
                release
            } else {
                if (System.getenv("REQUIRE_RELEASE_SIGNING") == "true") {
                    throw GradleException(
                        "Release signing is required but no keystore was provided. " +
                            "Set the ANDROID_KEYSTORE_* secrets (see docs/RELEASING.md)."
                    )
                }
                signingConfigs.getByName("debug")
            }
        }
    }

    lint {
        checkReleaseBuilds = false
        disable += "InvalidPackage"
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation(platform("com.google.firebase:firebase-bom:33.11.0"))
    implementation("com.google.firebase:firebase-firestore")

    // Beat This! (AutoMix beat and downbeat tracking, docs/PLAN-automix-v2.md P2). MIT. 1.32.0 is
    // the latest release on Maven Central; its arm64-v8a libraries have 16 KB page-aligned LOAD
    // segments (checked with the ELF program headers, see THIRD_PARTY/NOTICE and the AM3 report).
    implementation("com.microsoft.onnxruntime:onnxruntime-android:1.32.0")

    // JVM unit tests (./gradlew :app:testDebugUnitTest). The tests run on the PC, so they get the
    // desktop build of ONNX Runtime, and the Android one (whose classes load a .so that does not
    // exist there) is taken off their classpath below.
    testImplementation("junit:junit:4.13.2")
    testImplementation("com.microsoft.onnxruntime:onnxruntime:1.32.0")
}

configurations.matching { it.name.contains("UnitTest") }.configureEach {
    exclude(group = "com.microsoft.onnxruntime", module = "onnxruntime-android")
}

