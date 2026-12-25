import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing material lives OUTSIDE the repository.
// Path: $BILITV_KEY_PROPERTIES, default android/key.properties (git-ignored)
// (keys: storeFile, storePassword, keyAlias, keyPassword). Never commit it.
val keyPropertiesFile = file(
    System.getenv("BILITV_KEY_PROPERTIES")
        ?: rootProject.file("key.properties").path
)
val keyProperties = Properties().apply {
    if (keyPropertiesFile.exists()) FileInputStream(keyPropertiesFile).use { load(it) }
}

android {
    namespace = "com.bili.tv.bili_tv_app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Own application id: independent from upstream builds.
        applicationId = "io.github.laruhung.bilytv"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        // BilyTV uses a single integer version: versionName == versionCode (e.g. "3").
        versionName = flutter.versionCode.toString()

        // 32-bit ARM only (also runs on arm64 devices).
        ndk {
            abiFilters += listOf("armeabi-v7a")
        }
    }

    // Keep the universal APK ARM-only (some AARs ship x86_64 libs regardless of abiFilters).
    packaging {
        jniLibs {
            excludes += listOf("lib/x86/**", "lib/x86_64/**", "lib/arm64-v8a/**")
        }
    }

    signingConfigs {
        create("release") {
            if (keyPropertiesFile.exists()) {
                storeFile = file(keyProperties.getProperty("storeFile"))
                storePassword = keyProperties.getProperty("storePassword")
                keyAlias = keyProperties.getProperty("keyAlias")
                keyPassword = keyProperties.getProperty("keyPassword")
                storeType = "PKCS12"
            }
        }
    }

    buildTypes {
        release {
            // Never fall back to the debug key for release artifacts
            // (release tasks fail below when the signing file is missing).
            signingConfig = signingConfigs.getByName("release")
            isDebuggable = false
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

tasks.configureEach {
    if (name.contains("Release") && (name.startsWith("assemble") || name.startsWith("bundle") || name.startsWith("package"))) {
        doFirst {
            if (!keyPropertiesFile.exists()) {
                throw GradleException("Release signing config not found: ${keyPropertiesFile.path}")
            }
        }
    }
}
