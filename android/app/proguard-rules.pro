# Keep Flutter engine & plugin classes invoked via JNI/reflection
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }
-keepclassmembers class * {
    @androidx.annotation.Keep <methods>;
}

# Keep Google ML Kit, Document Scanner, Google Sign-In & Play Services reflection/JNI hooks
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.gms.tasks.** { *; }
-keep class com.google.android.gms.auth.** { *; }
-keep class com.google.android.libraries.identity.googleid.** { *; }
-dontwarn com.google.mlkit.**
-dontwarn com.google.android.play.core.**
-dontwarn com.google.android.gms.**
-dontwarn com.google.android.libraries.identity.googleid.**

# Keep CameraX & Camera2 bindings
-keep class androidx.camera.** { *; }
-keepclassmembers class androidx.camera.** { *; }

# Keep Biometric & FlutterSecureStorage (Tink / AndroidX Security Crypto)
-keep class androidx.biometric.** { *; }
-keep class androidx.security.crypto.** { *; }
-keep class com.it_nomads.fluttersecurestorage.** { *; }
-keep class com.google.crypto.tink.** { *; }
-dontwarn com.google.crypto.tink.**
-dontwarn com.google.errorprone.annotations.**

# Keep SQLite (sqflite) & Printing / File Picker plugin channels
-keep class com.tekartik.sqflite.** { *; }
-keep class net.nfet.flutter.printing.** { *; }
-keep class com.mr.flutter.plugin.filepicker.** { *; }

# Keep crypto / AES libraries
-dontwarn org.bouncycastle.**
-dontwarn javax.annotation.**
