import java.util.Properties

plugins {
    id("com.android.application")
    // Firebase Cloud Messaging (push notifications): settings from google-services.json
    id("com.google.gms.google-services")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val releaseKeyFile = file(
    System.getenv("SKINCARE_KEY_PROPERTIES") ?: "C:/SkinCareData/secrets/key.properties",
)
val releaseKey: Properties? =
    if (releaseKeyFile.exists()) {
        Properties().apply { releaseKeyFile.inputStream().use { load(it) } }
    } else {
        null
    }

android {
    namespace = "com.mostafanassar.skincare"
    // 37, not Flutter's 36: flutter_local_notifications, permission_handler and androidx.core
    // 1.19 need it. Phones from minSdk (Android 7) still work: this only sets the APIs we can call.
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // newer Java date/time APIs on old phones (needed by flutter_local_notifications)
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Permanent: Google sign-in and Firebase are registered with this id.
        applicationId = "com.mostafanassar.skincare"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            // The release key lives OUTSIDE the repo (Phase 6 Step 4): C:\SkinCareData\secrets\key.properties
            // (another place with SKINCARE_KEY_PROPERTIES). Never committed; a backup copy is kept elsewhere.
            if (releaseKey != null) {
                storeFile = file(releaseKey.getProperty("storeFile"))
                storePassword = releaseKey.getProperty("storePassword")
                keyAlias = releaseKey.getProperty("keyAlias")
                keyPassword = releaseKey.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
        }
    }
}

// A release build without the key stops with a clear message, never signed with the debug key
// (a debug-signed "release" could not be updated by the real one later).
gradle.taskGraph.whenReady {
    val buildsRelease = allTasks.any { it.project == project && it.name.contains("Release") }
    if (buildsRelease && releaseKey == null) {
        throw GradleException(
            "Release signing key not found: $releaseKeyFile. " +
                "Restore key.properties and skincare-release.jks from the backup copy.",
        )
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

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
}
