import java.io.FileInputStream
import java.util.Properties
import java.security.KeyStore
import java.security.MessageDigest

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

/** SHA-256 of the release signing certificate, from key.properties. */
fun releaseCertSha256(): String {
    val ks = KeyStore.getInstance("PKCS12")
    val file = rootProject.file(keystoreProperties["storeFile"] as String)
    val pass = (keystoreProperties["storePassword"] as String).toCharArray()
    val loaded = try {
        file.inputStream().use { ks.load(it, pass) }
        ks
    } catch (e: Exception) {
        // Older JKS-format keystores
        KeyStore.getInstance("JKS").also { jks ->
            file.inputStream().use { jks.load(it, pass) }
        }
    }
    val cert = loaded.getCertificate(keystoreProperties["keyAlias"] as String)
        ?: throw GradleException("Key alias in android/key.properties is not in the keystore.")
    return MessageDigest.getInstance("SHA-256").digest(cert.encoded)
        .joinToString("") { "%02x".format(it) }
}

// Version codes. Flutter adds 2000 to arm64 --split-per-abi APKs (pubspec +8
// installs as 2008) but nothing to universal APKs or app bundles. Installed
// copies are on 2007+, so a universal or Play build numbered 8 would be a
// downgrade that Android refuses. Split arm64 builds are the normal release;
// any other release must be given its code explicitly:
//   flutter build appbundle --build-number=<2000 + N> ...
val minReleaseVersionCode = 2008
// A release signed with the debug key cannot update anyone's install. Refuse
// to build one unless that is asked for (-PallowDebugSigning, for CI checks).
gradle.taskGraph.whenReady {
    val releaseSigned = android.signingConfigs.findByName("release") != null
    val buildsRelease = allTasks.any {
        it.project == project && it.name.contains("Release") &&
            (it.name.startsWith("assemble") || it.name.startsWith("bundle") ||
                it.name.startsWith("package"))
    }
    val splitPerAbi = project.findProperty("split-per-abi")?.toString() == "true"
    val effectiveCode = flutter.versionCode + if (splitPerAbi) 2000 else 0
    if (buildsRelease && effectiveCode < minReleaseVersionCode) {
        throw GradleException(
            "This release would have versionCode $effectiveCode, lower than installed " +
                "copies ($minReleaseVersionCode+): Android would refuse it as a downgrade. " +
                "Build with --split-per-abi, or pass --build-number=<2000 + N> " +
                "(see RELEASING.md)."
        )
    }
    // Every release must carry the SAME signing certificate as the copies
    // people have installed, or Android refuses the update ("App not
    // installed" / "conflicts with an existing package") and the only way
    // out is uninstalling, which deletes the prayer journal. key.properties
    // pointing at the wrong keystore or alias is caught here, at build time.
    if (buildsRelease && releaseSigned) {
        val expected = (project.findProperty("salati.releaseCertSha256") as String?)
            ?.lowercase()?.replace(":", "")?.trim()
        if (!expected.isNullOrEmpty()) {
            val actual = releaseCertSha256()
            if (actual != expected) {
                throw GradleException(
                    "The release keystore in android/key.properties is not Salati's release " +
                        "key (certificate SHA-256 $actual, expected $expected). An APK signed " +
                        "with it could not update installed copies. Use the original " +
                        "upload-keystore.jks (see RELEASING.md)."
                )
            }
        }
    }
    if (buildsRelease && !releaseSigned && !project.hasProperty("allowDebugSigning")) {
        throw GradleException(
            "android/key.properties not found: this release would be signed with the " +
                "debug key and could not update an installed Salati. Add the keystore, " +
                "or pass -PallowDebugSigning to build an unsigned-for-release test artifact."
        )
    }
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
