// Standalone Gradle build for the Wear OS app. Deliberately NOT included in
// android/settings.gradle.kts, so it can never affect the Flutter phone build.
pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        mavenCentral()
    }
}

rootProject.name = "salati-wear"
include(":app")
