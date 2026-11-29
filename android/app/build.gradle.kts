import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

val generatedAgconnectAssetsDir = layout.buildDirectory.dir("generated/agconnectAssets")

val prepareAgconnectAssets by tasks.registering {
    val sourceFile = project.file("agconnect-services.json")
    val outputDirProvider = generatedAgconnectAssetsDir
    inputs.files(project.files(sourceFile))
    outputs.dir(outputDirProvider)
    doLast {
        val outDir = outputDirProvider.get().asFile
        outDir.deleteRecursively()
        if (sourceFile.exists()) {
            outDir.mkdirs()
            sourceFile.copyTo(outDir.resolve("agconnect-services.json"), overwrite = true)
        }
    }
}

android {
    namespace = "app.theaver.messenger"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        applicationId = "app.theaver.messenger"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        getByName("debug") {
            val localKeystore = file("debug.keystore")
            if (localKeystore.exists()) {
                storeFile = localKeystore
                storePassword = "android"
                keyAlias = "androiddebugkey"
                keyPassword = "android"
            }
        }
        create("release") {
            val keyAliasProp = keystoreProperties.getProperty("keyAlias") ?: System.getenv("ANDROID_KEY_ALIAS")
            val keyPasswordProp = keystoreProperties.getProperty("keyPassword") ?: System.getenv("ANDROID_KEY_PASSWORD")
            val storeFileProp = keystoreProperties.getProperty("storeFile")
            val storePasswordProp = keystoreProperties.getProperty("storePassword") ?: System.getenv("ANDROID_STORE_PASSWORD")
            val releaseKeystore = if (!storeFileProp.isNullOrBlank()) file(storeFileProp) else file("release-keystore.jks")
            if (releaseKeystore.exists() && !keyAliasProp.isNullOrBlank() && !storePasswordProp.isNullOrBlank()) {
                keyAlias = keyAliasProp
                keyPassword = if (!keyPasswordProp.isNullOrBlank()) keyPasswordProp else storePasswordProp
                storeFile = releaseKeystore
                storePassword = storePasswordProp
            } else {
                val localDebugKeystore = file("debug.keystore")
                if (localDebugKeystore.exists()) {
                    storeFile = localDebugKeystore
                    storePassword = "android"
                    keyAlias = "androiddebugkey"
                    keyPassword = "android"
                }
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }

    sourceSets {
        getByName("main") {
            assets.srcDir(generatedAgconnectAssetsDir)
        }
    }

    packaging {
        jniLibs {
            excludes += listOf(
                "**/libmdk*.so",
                "**/libffmpeg*.so",
                "**/libfvp*.so"
            )
        }
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    implementation("androidx.fragment:fragment-ktx:1.6.1")
    implementation("androidx.appcompat:appcompat:1.6.1")
    implementation("com.google.android.material:material:1.9.0")
    // HMS Core Push Kit is provided by the huawei_push Flutter plugin
    implementation("com.huawei.agconnect:agconnect-core:1.9.1.300")
    // Compile-time access for the native chat notification services
    // (TheaverFirebaseMessagingService / TheaverHmsMessageService); the runtime
    // artifacts come from the firebase_messaging and huawei_push plugins.
    compileOnly(platform("com.google.firebase:firebase-bom:33.16.0"))
    compileOnly("com.google.firebase:firebase-messaging")
    compileOnly("com.huawei.hms:push:6.13.0.300")
    implementation("androidx.core:core-ktx:1.13.1")
    implementation("com.google.android.gms:play-services-auth-api-phone:18.1.0")
}

flutter {
    source = "../.."
}

if (file("google-services.json").exists()) {
    apply(plugin = "com.google.gms.google-services")
}

if (file("agconnect-services.json").exists()) {
    apply(plugin = "com.huawei.agconnect")
}

tasks.matching {
    it.name == "preBuild" ||
        ((it.name.startsWith("merge") || it.name.startsWith("generate")) && it.name.endsWith("Assets"))
}.configureEach {
    dependsOn(prepareAgconnectAssets)
}

