pluginManagement {
    repositories { google(); mavenCentral(); gradlePluginPortal() }
}
dependencyResolutionManagement {
    repositories {
        google()
        mavenCentral()
        maven {
            url = uri("../m2")
            content { includeGroup("com.lagradost.api") }
        }
        maven("https://jitpack.io") { content { includeGroupByRegex("com\\.github\\..*") } } // NiceHttp, NewPipeExtractor
    }
}
rootProject.name = "vyse-cloudstream-android"
