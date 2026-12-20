# Paws Music (Pawse) — Android R8 / ProGuard Keep Rules
# Preserves Flutter engine, Drift/SQLite JNI, audio_service/just_audio,
# FileProvider, Android AudioEffect bridges, and custom Kotlin MethodChannels.

-keep class com.example.paws_music.** { *; }
-keepclassmembers class com.example.paws_music.** { *; }

# Flutter Engine & Plugin Registration
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

# SQLite / Drift Native Assets & JNA
-keep class eu.simonbinder.sqlite3.** { *; }
-keepclassmembers class eu.simonbinder.sqlite3.** { *; }
-keep class com.tekartik.sqflite.** { *; }
-keep class com.sun.jna.** { *; }
-keepclassmembers class * extends com.sun.jna.** { *; }
-keepclasseswithmembernames,includedescriptorclasses class * {
    native <methods>;
}

# Audio Service / MediaSession / ExoPlayer / JustAudio
-keep class com.ryanheise.audioservice.** { *; }
-keep class com.ryanheise.just_audio.** { *; }
-keep class androidx.media.** { *; }
-keep class androidx.media3.** { *; }
-keep class com.google.android.exoplayer2.** { *; }
-keep class android.support.v4.media.** { *; }

# Android FileProvider & Hardware AudioEffect APIs
-keep class androidx.core.content.FileProvider { *; }
-keep class android.media.audiofx.** { *; }

# AndroidX JavaScriptEngine (YouTube challenge solver sandbox)
-keep class androidx.javascriptengine.** { *; }

# Optional compile-time & Flutter Play Store deferred-components references
-dontwarn com.google.android.play.core.splitcompat.SplitCompatApplication
-dontwarn com.google.android.play.core.splitinstall.SplitInstallException
-dontwarn com.google.android.play.core.splitinstall.SplitInstallManager
-dontwarn com.google.android.play.core.splitinstall.SplitInstallManagerFactory
-dontwarn com.google.android.play.core.splitinstall.SplitInstallRequest$Builder
-dontwarn com.google.android.play.core.splitinstall.SplitInstallRequest
-dontwarn com.google.android.play.core.splitinstall.SplitInstallSessionState
-dontwarn com.google.android.play.core.splitinstall.SplitInstallStateUpdatedListener
-dontwarn com.google.android.play.core.tasks.OnFailureListener
-dontwarn com.google.android.play.core.tasks.OnSuccessListener
-dontwarn com.google.android.play.core.tasks.Task
-dontwarn javax.annotation.**
-dontwarn com.google.errorprone.annotations.**
-dontwarn org.checkerframework.**
-dontwarn org.codehaus.mojo.animal_sniffer.**
