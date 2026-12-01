import org.jetbrains.kotlin.gradle.dsl.JvmTarget
import java.util.Properties

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.compose)
}

// versionName follows the phone app (pubspec.yaml "version: x.y.z+N"). Every
// APK/AAB in one Play listing needs its own versionCode, so the watch build
// uses wearVersionCodeOffset + N. Override with -PwearVersionCode=<int>.
val wearVersionCodeOffset = 1_000_000
val pubspecVersion: Pair<String, Int> = run {
    val line = rootProject.file("../pubspec.yaml").takeIf { it.exists() }
        ?.readLines()?.firstOrNull { it.startsWith("version:") }
    val raw = line?.substringAfter(":")?.trim() ?: "1.0.0+1"
    raw.substringBefore('+') to (raw.substringAfter('+', "1").toIntOrNull() ?: 1)
}

// Same upload key as the phone app (android/key.properties, gitignored).
// Without it, release builds are signed with the debug key.
val phoneAndroidDir = rootProject.file("../android")
val keystorePropertiesFile = phoneAndroidDir.resolve("key.properties")
val keystoreProperties = Properties().apply {
    if (keystorePropertiesFile.exists()) keystorePropertiesFile.inputStream().use { load(it) }
}

android {
    // Build-internal namespace; the on-device identity is applicationId.
    namespace = "app.salati.wear"
    compileSdk = 36

    defaultConfig {
        // Same as the phone app so Play ships it in the same listing (Wear OS form factor).
        applicationId = "app.salati.prayer"
        minSdk = 30 // Wear OS 3+
        targetSdk = 36
        versionName = pubspecVersion.first
        versionCode = (findProperty("wearVersionCode") as String?)?.toInt()
            ?: (wearVersionCodeOffset + pubspecVersion.second)
    }

    signingConfigs {
        if (keystorePropertiesFile.exists()) {
            create("release") {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = phoneAndroidDir.resolve(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildFeatures {
        compose = true
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(JvmTarget.JVM_17)
    }
}

dependencies {
    implementation(libs.adhan)

    implementation(libs.androidx.core)
    implementation(libs.activity.compose)
    implementation(libs.wear.compose.material)
    implementation(libs.wear.compose.foundation)
    implementation(libs.wear.compose.navigation)
    implementation(libs.kotlinx.coroutines.android)

    implementation(libs.wear.tiles)
    implementation(libs.wear.protolayout)
    implementation(libs.wear.protolayout.expression)
    implementation(libs.wear.complications.data.source)

    implementation(libs.play.services.location)

    testImplementation(libs.junit)
    testImplementation(libs.icu4j)
}
