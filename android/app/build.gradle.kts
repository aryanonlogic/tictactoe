import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystorePropertiesFile.inputStream().use { keystoreProperties.load(it) }
}

android {
    namespace = "com.lucenq.tictactoe"
    compileSdk = 35

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.lucenq.tictactoe"
        minSdk = 29
        targetSdk = 35
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            if (keystorePropertiesFile.exists()) {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                storeFile = file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
            }
        }
    }

    buildTypes {
        release {
            // Updates install over the existing app only if the signature is identical, so the release build is
            // ALWAYS signed with the original identity (see context.md "Signing identity"); it never falls back
            // to the debug key. No key.properties = the release build fails loudly (see the task-graph guard below).
            signingConfig = signingConfigs.getByName("release")
            isMinifyEnabled = true
            isShrinkResources = true
            isDebuggable = false
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }

    packaging {
        resources.excludes += setOf("META-INF/*.version", "META-INF/LICENSE*", "META-INF/NOTICE*", "DebugProbesKt.bin", "kotlin-tooling-metadata.json")
    }

    lint {
        checkReleaseBuilds = false
        abortOnError = false
    }
}

// A release artifact signed with the wrong key would refuse to update the installed app, so refuse to build one.
gradle.taskGraph.whenReady {
    val releasing = allTasks.any { t ->
        t.project == project && t.name.contains("Release") &&
            (t.name.startsWith("assemble") || t.name.startsWith("bundle") || t.name.startsWith("package") || t.name.startsWith("sign"))
    }
    if (releasing && !keystorePropertiesFile.exists()) {
        throw GradleException(
            "android/key.properties is missing. The release APK must be signed with the original release keystore " +
                "(SHA-256 fe0c6d5d043b1b9bbe51440ad3672015397957268795f7079ec80e1194d38b82) so it updates in place. " +
                "See context.md > Signing identity."
        )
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
    implementation("androidx.media3:media3-exoplayer:1.5.1")
    implementation("androidx.media3:media3-ui:1.5.1")
    implementation("androidx.media3:media3-extractor:1.5.1")
    implementation("androidx.core:core:1.13.1")
    testImplementation("junit:junit:4.13.2")
}
