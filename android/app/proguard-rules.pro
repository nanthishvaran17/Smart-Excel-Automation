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

# Keep Flutter plugin classes whose MethodCallHandlers/JNI callbacks are invoked dynamically
-keep class com.tekartik.sqflite.** { *; }
-keep class net.nfet.flutter.printing.** { *; }
-keep class com.mr.flutter.plugin.filepicker.** { *; }
-keep class com.it_nomads.fluttersecurestorage.** { *; }
-keep class com.eyedeadevelopment.fluttertts.** { *; }
-keep class com.csdcorp.speech_to_text.** { *; }
-keep class com.baseflow.permissionhandler.** { *; }
-keep class dev.fluttercommunity.plus.share.** { *; }
-keep class io.flutter.plugins.** { *; }

# Keep on-device ML Kit & CameraX bridges across 32-bit/64-bit release builds
-keep class com.google_mlkit_commons.** { *; }
-keep class com.google_mlkit_text_recognition.** { *; }
-keep class com.google_mlkit_barcode_scanning.** { *; }
-keep class com.google_mlkit_document_scanner.** { *; }
-keep class com.google.mlkit.** { *; }
-keep class androidx.camera.** { *; }
-keep class androidx.biometric.** { *; }
-keep class androidx.credentials.** { *; }
-keep class com.google.android.gms.auth.** { *; }
-keep class com.google.android.gms.common.** { *; }

# Keep JNI Flutter bridges (used by path_provider_android)
-keep class com.github.dart_lang.jni.** { *; }
-keep class com.github.dart_lang.jni_flutter.** { *; }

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
