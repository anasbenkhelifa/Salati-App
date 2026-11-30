# Flutter specific rules
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

# Keep Just Audio plugin
-keep class com.google.android.exoplayer2.** { *; }
-keep class com.jcraft.jzlib.** { *; }

# Keep Geolocator plugin
-keep class com.baseflow.geolocator.** { *; }

# Keep Flutter Local Notifications
-keep class com.dexterous.flutterlocalnotifications.** { *; }
# ...and the Gson it uses to persist scheduled notifications (without these,
# R8 full mode strips generic signatures and loading the saved schedule
# crashes with "Missing type parameter").
-keep class com.google.gson.reflect.TypeToken { *; }
-keep class * extends com.google.gson.reflect.TypeToken
-keepattributes InnerClasses,EnclosingMethod
-keep class * extends com.google.gson.TypeAdapter
-keep class * implements com.google.gson.TypeAdapterFactory
-keep class * implements com.google.gson.JsonSerializer
-keep class * implements com.google.gson.JsonDeserializer
-keepclassmembers,allowobfuscation class * {
  @com.google.gson.annotations.SerializedName <fields>;
}

# Keep our app classes
-keep class com.example.adhan_app.** { *; }

# Keep media session for volume button handling
-keep class androidx.media.** { *; }

# Prevent R8 from removing classes used via reflection
-keepattributes *Annotation*
-keepattributes Signature
-keepattributes Exceptions

# Ignore missing Play Core classes (not used in this app)
-dontwarn com.google.android.play.core.**

# Ignore missing classes from deferred components (not used)
-dontwarn io.flutter.embedding.engine.deferredcomponents.**

# Strip verbose/debug logging from release builds (the live-notification and
# alarm paths log a lot; warnings/errors are kept for bug reports)
-assumenosideeffects class android.util.Log {
    public static int v(...);
    public static int d(...);
}
