import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// This ID is only for a debug-signed trial; the permanent Play ID is undecided.
val playTrial = providers.gradleProperty("mushaPlayTrial").orNull == "true"

android {
    namespace = "org.musha.musha_viewer"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = if (playTrial) "org.musha.musha_viewer.play" else "org.musha.musha_viewer"
        if (playTrial) {
            // Flutter pre-populates this set with every supported ABI.
            // AAB delivery must exclude partial ABI sets from plugins or a prior APK.
            ndk {
                abiFilters.clear()
                abiFilters.add("arm64-v8a")
            }
        }
        // Android 10 and later: scoped storage only, so the Storage Access
        // Framework is the single file access model.
        minSdk = 29
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Release APKs for GitHub Releases are signed with the key described by
    // android/key.properties (created by CI from secrets; never committed).
    // Without it, release builds use the debug key for local testing.
    val keyProperties = Properties().apply {
        val file = rootProject.file("key.properties")
        if (file.exists()) file.inputStream().use { load(it) }
    }
    signingConfigs {
        if (keyProperties.containsKey("storeFile")) {
            create("release") {
                storeFile = file(keyProperties.getProperty("storeFile"))
                storePassword = keyProperties.getProperty("storePassword")
                keyAlias = keyProperties.getProperty("keyAlias")
                keyPassword = keyProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (playTrial) signingConfigs.getByName("debug")
                else signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
        }
    }

    sourceSets["main"].jniLibs.srcDir("../../native/c2pa/target/android/jniLibs")
}

// Build the Rust library before packaging native libraries.
val buildC2pa by tasks.registering(Exec::class) {
    workingDir = rootProject.projectDir.parentFile
    commandLine("sh", "scripts/build-c2pa-android.sh")
}
tasks.named("preBuild") { dependsOn(buildC2pa) }

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
