# Huawei Push Kit & AGConnect ProGuard/R8 rules
-keepattributes *Annotation*
-keepattributes Exceptions
-keepattributes InnerClasses
-keepattributes Signature
-keepattributes SourceFile,LineNumberTable

# Huawei AGConnect Core & Config (prevent R8 from stripping AGConnectServicesConfig / ServiceRegistrar)
-keep class com.huawei.agconnect.** { *; }
-dontwarn com.huawei.agconnect.**

# Huawei HMF Tasks & UpdateSDK
-keep class com.huawei.hmf.** { *; }
-dontwarn com.huawei.hmf.**
-keep class com.huawei.updatesdk.** { *; }
-dontwarn com.huawei.updatesdk.**

# Huawei Push Kit
-keep class com.huawei.hms.** { *; }
-dontwarn com.huawei.hms.**
-keep class com.huawei.hms.push.** { *; }
-keep class com.huawei.hms.support.** { *; }
-keep class com.huawei.hms.adapter.** { *; }
-keep class com.huawei.hms.framework.** { *; }
-keep class com.huawei.hms.utils.** { *; }
-keep class com.huawei.hms.common.** { *; }
-keep class com.huawei.hms.network.** { *; }

# Huawei Analytics (required by HMS Push internally)
-keep class com.huawei.hianalytics.** { *; }
-keep class com.huawei.hianalytics.process.** { *; }
-keep class com.huawei.hianalytics.util.** { *; }
-dontwarn com.huawei.hianalytics.**

# Huawei Secure Android (encryption utils)
-keep class com.huawei.secure.android.common.** { *; }
-dontwarn com.huawei.secure.android.common.**

# BouncyCastle (used by HMS Secure Android)
-keep class org.bouncycastle.** { *; }
-dontwarn org.bouncycastle.**

# Huawei device-specific classes (only available on Huawei devices at runtime)
-keep class com.huawei.android.os.BuildEx$VERSION { *; }
-dontwarn com.huawei.android.os.BuildEx$VERSION

# Huawei external storage (only available on Huawei devices at runtime)
-keep class com.huawei.libcore.io.** { *; }
-dontwarn com.huawei.libcore.io.**

# HMS Update Adapter
-keep class com.huawei.hms.availableupdate.** { *; }
-dontwarn com.huawei.hms.availableupdate.**

# Firebase Cloud Messaging & Google Play Services availability reflection
-keep class com.google.firebase.messaging.** { *; }
-keep class com.google.android.gms.common.GoogleApiAvailability { *; }
-dontwarn com.google.android.gms.common.GoogleApiAvailability

# Keep FlutterRenderer SurfaceProducer GL texture fallback flag used for Huawei/Kirin API 31+
-keepclassmembers class io.flutter.embedding.engine.renderer.FlutterRenderer {
    public static boolean debugForceSurfaceProducerGlTextures;
}
