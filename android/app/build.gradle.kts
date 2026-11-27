import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after Android and Kotlin plugins
    id("dev.flutter.flutter-gradle-plugin")
    // Google services plugin must be applied after the Android application plugin
    id("com.google.gms.google-services")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

// Validate release credentials only for release packaging tasks.
// Debug builds remain available without release signing credentials.
val validateReleaseSigning = tasks.register("validateReleaseSigning") {
    doLast {
        if (!keystorePropertiesFile.isFile) {
            throw GradleException(
                "Release signing is unavailable: android/key.properties is missing."
            )
        }

        val requiredProperties = listOf(
            "storeFile",
            "keyAlias",
            "storePassword",
            "keyPassword"
        )
        val missingProperties = requiredProperties.filter {
            keystoreProperties.getProperty(it).isNullOrBlank()
        }

        if (missingProperties.isNotEmpty()) {
            throw GradleException(
                "Release signing configuration is incomplete. Missing: " +
                    missingProperties.joinToString(", ")
            )
        }

        val configuredKeystore =
            project.file(keystoreProperties.getProperty("storeFile"))

        if (!configuredKeystore.isFile) {
            throw GradleException(
                "Release keystore does not exist: ${configuredKeystore.absolutePath}"
            )
        }

        logger.lifecycle("Release signing configuration validated.")
    }
}

tasks.configureEach {
    if (
        (name.startsWith("package") || name.startsWith("bundle")) &&
        name.endsWith("Release")
    ) {
        dependsOn(validateReleaseSigning)
    }
}

android {
    namespace = "com.example.my_sadhna"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.example.my_sadhna"
        // Enforce minimum SDK 21 for Firebase Messaging and Supabase
        minSdk = flutter.minSdkVersion.coerceAtLeast(21)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        multiDexEnabled = true
    }

    signingConfigs {
        create("release") {
            keyAlias = keystoreProperties.getProperty("keyAlias")
            keyPassword = keystoreProperties.getProperty("keyPassword")
            storeFile = keystoreProperties.getProperty("storeFile")?.let { file(it) }
            storePassword = keystoreProperties.getProperty("storePassword")
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}