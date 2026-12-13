# Keep Flutter engine & plugin entrypoints invoked via JNI/reflection
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.embedding.** { *; }
-keepclassmembers class * {
    @androidx.annotation.Keep <methods>;
    @androidx.annotation.Keep <fields>;
}
-keep @androidx.annotation.Keep class * { *; }

# Keep Flutter plugin classes whose MethodCallHandlers are registered dynamically
-keep class com.tekartik.sqflite.** { *; }
-keep class net.nfet.flutter.printing.** { *; }
-keep class com.mr.flutter.plugin.filepicker.** { *; }
-keep class com.it_nomads.fluttersecurestorage.** { *; }

# Allow R8 to shrink unused ML Kit, CameraX, Play Services & Tink classes using
# each library's bundled consumer-proguard-rules while suppressing harmless warnings
-dontwarn com.google.mlkit.**
-dontwarn com.google.android.play.core.**
-dontwarn com.google.android.gms.**
-dontwarn com.google.android.libraries.identity.googleid.**
-dontwarn com.google.crypto.tink.**
-dontwarn com.google.errorprone.annotations.**
-dontwarn org.bouncycastle.**
-dontwarn javax.annotation.**
