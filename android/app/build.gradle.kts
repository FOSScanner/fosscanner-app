import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing lives outside version control (android/key.properties, gitignored;
// see android/key.properties.example). Debug and release verification tasks do not need
// this file, but release artifact tasks must never fall back to the debug key.
val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties()
val hasReleaseKeystore = keystorePropertiesFile.exists()
val fdroidUnsigned = providers.gradleProperty("fdroidUnsigned").orNull == "true"
if (fdroidUnsigned && hasReleaseKeystore) {
    throw GradleException("F-Droid unsigned builds require a checkout without android/key.properties.")
}
if (hasReleaseKeystore) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
    // CI passes the password directly: .properties parsing would otherwise
    // interpret backslashes and strip leading whitespace from the secret.
    System.getenv("ANDROID_KEYSTORE_PASSWORD")?.let { password ->
        keystoreProperties.setProperty("storePassword", password)
        keystoreProperties.setProperty("keyPassword", password)
    }
}

gradle.taskGraph.whenReady {
    val releaseArtifactTask =
        Regex("^(assemble|bundle|package).*Release(?:Bundle|UniversalApk)?\$")
    val requestsReleaseArtifact = allTasks.any { task ->
        releaseArtifactTask.matches(task.name)
    }
    if (requestsReleaseArtifact && !hasReleaseKeystore && !fdroidUnsigned) {
        throw GradleException(
            "Release signing is required: copy android/key.properties.example " +
                "to android/key.properties and configure a release keystore.",
        )
    }
}

android {
    namespace = "com.fosscanner.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    buildFeatures {
        resValues = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.fosscanner.app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        resValue("string", "app_name", "FOSScanner")
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    buildTypes {
        debug {
            applicationIdSuffix = ".debug"
            versionNameSuffix = "-debug"
            resValue("string", "app_name", "FOSScanner Debug")
        }
        release {
            if (fdroidUnsigned) {
                signingConfig = null
            } else if (hasReleaseKeystore) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    // On-device OCR + native searchable-PDF renderer (libtesseract's own
    // TessPdfRenderer) backing lib/services/ocr_service.dart's MethodChannel
    // bridge (MainActivity.kt). No off-the-shelf Flutter OCR/PDF plugin is
    // used — see MainActivity.kt for why.
    implementation("cz.adaptech.tesseract4android:tesseract4android:4.9.0")
    testImplementation("junit:junit:4.13.2")
    androidTestImplementation("androidx.test:runner:1.6.2")
}

flutter {
    source = "../.."
}
