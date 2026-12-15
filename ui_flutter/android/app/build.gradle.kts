import java.util.Properties

val releaseKeystorePropertiesFile = rootProject.file("key.properties")
val releaseKeystoreProperties = Properties()
val releaseSigningConfigured = releaseKeystorePropertiesFile.exists()
val releaseTaskRequested = gradle.startParameter.taskNames.any {
    it.contains("Release", ignoreCase = true)
}
// 仅允许显式生成独立包名的本地 APK。正式 APK / AAB 始终需要发行密钥。
val localPreview = providers.environmentVariable("GS3D_LOCAL_PREVIEW").orNull == "true"
if (localPreview && (gradle.startParameter.taskNames.singleOrNull()?.substringAfterLast(':') != "assembleRelease")) {
    throw GradleException("Local preview is restricted to assembleRelease.")
}
if (releaseTaskRequested && !releaseSigningConfigured && !localPreview) {
    throw GradleException(
        "Missing android/key.properties; configure the production keystore before a release build."
    )
}
if (releaseSigningConfigured && !localPreview) {
    releaseKeystorePropertiesFile.inputStream().use { releaseKeystoreProperties.load(it) }
}

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.geoscatter3d.ui_flutter"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.geoscatter3d.ui_flutter"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 29
        ndk { abiFilters += listOf("arm64-v8a", "x86_64") }
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    if (releaseSigningConfigured && !localPreview) {
        signingConfigs {
            create("release") {
                keyAlias = releaseKeystoreProperties["keyAlias"] as String
                keyPassword = releaseKeystoreProperties["keyPassword"] as String
                // key.properties 位于 android/ 根目录；相对路径也应相对
                // android/ 解析，而不是相对 android/app/ 模块目录。
                storeFile = rootProject.file(releaseKeystoreProperties["storeFile"] as String)
                storePassword = releaseKeystoreProperties["storePassword"] as String
            }
        }
    }

    buildTypes {
        release {
            if (localPreview) {
                applicationIdSuffix = ".preview"
                versionNameSuffix = "-preview"
                signingConfig = signingConfigs.getByName("debug")
            } else if (releaseSigningConfigured) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
    }
}

dependencies {
    // JVM 侧单测（清单 task-2 可测化点）：只用本地已缓存的 4.12，
    // 4.13.2 不在缓存里，离线环境会直接解析失败。
    testImplementation("junit:junit:4.12")
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
