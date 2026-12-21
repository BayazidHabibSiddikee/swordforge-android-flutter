plugins {
    id("com.google.gms.google-services") version "4.5.0" apply false
}

allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
// Pin the NDK used by every Android subproject (native plugins build against it).
// NOTE: this must be registered *before* the `evaluationDependsOn(":app")` block
// below — that call forces the subprojects to evaluate early, and Gradle refuses
// an `afterEvaluate` hook on a project that has already been evaluated.
subprojects {
    afterEvaluate {
        val androidExt = project.extensions.findByName("android")
        if (androidExt != null) {
            try {
                androidExt.javaClass.getMethod("setNdkVersion", String::class.java).invoke(androidExt, "28.2.13676358")
            } catch (e: Exception) {
                // ignore
            }
        }
    }
}

subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
