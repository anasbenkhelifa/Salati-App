import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // START: FlutterFire Configuration
    id("com.google.gms.google-services")
    id("com.google.firebase.crashlytics")
    // END: FlutterFire Configuration
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

android {
    namespace = "com.example.adhan_app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = "29.0.14206865"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true
    }

    kotlinOptions {
        jvmTarget = "17"
    }

    defaultConfig {
        // PERMANENT app identity on every device + Play Store. Never change this
        // — a change forces all users to uninstall before they can update.
        // (namespace stays com.example.adhan_app; it is build-internal only and
        // unrelated to the on-device package identity.)
        applicationId = "app.salati.prayer"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        // Google Play builds must not request REQUEST_INSTALL_PACKAGES nor
        // self-update (Device & Network Abuse policy). Build for Play with
        //   SALATI_STORE=play flutter build appbundle ...
        // (or -Pstore=play). Other builds keep the in-app APK updater.
        val playStoreBuild =
            (System.getenv("SALATI_STORE") ?: project.findProperty("store")?.toString() ?: "")
                .equals("play", ignoreCase = true)
        manifestPlaceholders["installPackagesPermission"] =
            if (playStoreBuild) "${applicationId}.permission.SELF_UPDATE_DISABLED"
            else "android.permission.REQUEST_INSTALL_PACKAGES"
    }

    signingConfigs {
        // Only configure release signing when key.properties exists. It is
        // gitignored, so contributors/CI without it must still be able to
        // build (debug, and release signed with the debug key) instead of
        // failing every task with "null cannot be cast to String".
        if (keystorePropertiesFile.exists()) {
            create("release") {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = rootProject.file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    testOptions {
        // android.util.Log etc. return defaults instead of throwing in JVM tests
        unitTests.isReturnDefaultValues = true
    }

    buildTypes {
        release {
            // Enable R8 code shrinking and optimization
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
            signingConfig = signingConfigs.findByName("release")
                ?: signingConfigs.getByName("debug").also {
                    logger.warn(
                        "WARNING: key.properties not found - this release build is signed " +
                            "with the DEBUG key and cannot update a Play/release install."
                    )
                }
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.0.4")
    // JVM unit tests for the pure scheduling logic (./gradlew testDebugUnitTest)
    testImplementation("junit:junit:4.13.2")
    // android.jar's org.json is a stub in local unit tests; use the real one
    testImplementation("org.json:json:20240303")
    // MediaSession and VolumeProvider for intercepting volume keys
    implementation("androidx.media:media:1.7.0")
}
