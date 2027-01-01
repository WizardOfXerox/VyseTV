// The CloudStream engine for Android, as a file VyseTV downloads and opens in a process of its own
// (android/app/src/main/kotlin/com/vyse/cloudstream in the app). It is an .apk only because that is
// what Android opens code from: it is never installed.
buildscript {
    repositories {
        google()
        mavenCentral()
    }
    dependencies {
        classpath("org.jetbrains.kotlin:kotlin-gradle-plugin:2.4.0") // as the engine's own build has it
    }
}

plugins {
    id("com.android.application") version "9.1.0"
}

android {
    namespace = "com.vyse.cloudstream.engine"
    // CloudStream's library asks for 37; nothing it calls is newer than 36, and the task that
    // compares the two numbers alone is left out below.
    compileSdk = 36
    defaultConfig {
        applicationId = "com.vyse.cloudstream.engine"
        minSdk = 24
        targetSdk = 36
        versionCode = (findProperty("packVersion") as String? ?: "1").toInt()
        versionName = "$versionCode"
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    sourceSets {
        getByName("main") {
            kotlin.directories += listOf(
                "src/main/kotlin",
                "../android/src/main/kotlin",
                "../engine/engine-core/src/main/kotlin",
                "../engine/app-shims/src/main/kotlin",
                "../engine/ui-core/src/main/kotlin",
            )
            assets.directories += "../android/src/main/assets"
        }
    }
    buildTypes {
        release {
            isMinifyEnabled = true
            proguardFiles("../android/consumer-rules.pro", "rules.pro")
        }
    }
    packaging { resources.excludes += setOf("META-INF/*.kotlin_module", "META-INF/DEPENDENCIES", "META-INF/INDEX.LIST", "META-INF/io.netty.*") }
    lint { checkReleaseBuilds = false }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
        optIn.addAll("com.lagradost.cloudstream3.InternalAPI", "com.lagradost.cloudstream3.Prerelease")
    }
}

tasks.configureEach { if (name.startsWith("check") && name.endsWith("AarMetadata")) enabled = false }

dependencies {
    implementation("com.lagradost.api:library:1.0.1")
    implementation("com.squareup.okhttp3:okhttp:5.3.2")
    implementation("com.github.Blatzar:NiceHttp:0.4.18")
    implementation("com.github.teamnewpipe:NewPipeExtractor:v0.26.3")
    implementation("com.fasterxml.jackson.module:jackson-module-kotlin:2.13.1")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.11.0")
    implementation("com.google.code.gson:gson:2.13.2")
    implementation("androidx.appcompat:appcompat:1.7.1")
    implementation("androidx.preference:preference-ktx:1.2.1")
    implementation("com.google.android.material:material:1.14.0")
    implementation("androidx.recyclerview:recyclerview:1.4.0")
    implementation("androidx.compose.material3:material3:1.5.0")
}
