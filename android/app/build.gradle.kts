import java.util.Properties

plugins {
    id("com.google.devtools.ksp")
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

// Play upload key, kept outside the repository. The file holds storeFile, storePassword,
// keyAlias and keyPassword. Without it, bundleRelease produces an unsigned bundle.
val uploadSigning = Properties().apply {
    val path = providers.gradleProperty("unpaged.uploadSigning").orNull
        ?: "${System.getProperty("user.home")}/.config/unpaged/upload-signing.properties"
    file(path).takeIf { it.isFile }?.inputStream()?.use { load(it) }
}

android {
    namespace = "dev.unpaged.android"
    compileSdk = 36
    buildToolsVersion = "36.0.0"
    ndkVersion = "28.2.13676358"
    externalNativeBuild { cmake { path = file("src/main/cpp/CMakeLists.txt"); version = "3.22.1" } }
    defaultConfig {
        // Permanent Play identity. Debug builds keep the development id (see androidComponents).
        applicationId = "com.andreibaludev.unpaged"
        minSdk = 26
        ndk { abiFilters += listOf("arm64-v8a", "x86_64") }
        targetSdk = 36
        // Raise versionCode for every Play upload.
        versionCode = 2
        versionName = "1.0.1"
    }
    signingConfigs {
        if (uploadSigning.isNotEmpty()) create("upload") {
            storeFile = file(uploadSigning.getProperty("storeFile"))
            storePassword = uploadSigning.getProperty("storePassword")
            keyAlias = uploadSigning.getProperty("keyAlias")
            keyPassword = uploadSigning.getProperty("keyPassword")
        }
    }
    buildTypes {
        release { signingConfig = signingConfigs.findByName("upload") }
    }
    buildFeatures { compose = true }
    testOptions {
        unitTests.isIncludeAndroidResources = true
        // Robolectric downloads its Android jars while the tests run. Maven Central rate-limits
        // GitHub's machines (HTTP 429), so fetch them from Google's mirror of it.
        unitTests.all {
            it.systemProperty(
                "robolectric.dependency.repo.url",
                "https://maven-central.storage-download.googleapis.com/maven2",
            )
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    lint {
        warningsAsErrors = true
        // Stable compatible versions are deliberate; upgrades are reviewed separately.
        disable += setOf("AndroidGradlePluginVersion", "GradleDependency")
    }
}
androidComponents {
    // Debug installs beside the Play build; E2E and fixtures target this id.
    onVariants(selector().withBuildType("debug")) { it.applicationId.set("dev.unpaged.android.development") }
}
kotlin { compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17) } }

dependencies {
    ksp("com.google.mlkit:genai-schema-compiler:1.0.0-alpha1")
    implementation("com.google.mlkit:genai-prompt:1.0.0-beta4")
    implementation("androidx.exifinterface:exifinterface:1.3.6")
    implementation("androidx.work:work-runtime-ktx:2.10.5")
    implementation("androidx.media3:media3-exoplayer:1.8.0")
    implementation("androidx.media3:media3-session:1.8.0")
    implementation("androidx.mediarouter:mediarouter:1.8.1")
    implementation(platform("androidx.compose:compose-bom:2025.10.01"))
    implementation("androidx.activity:activity-compose:1.11.0")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended:1.7.8")
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.9.4")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.9.4")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.10.2")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.robolectric:robolectric:4.16")
}
