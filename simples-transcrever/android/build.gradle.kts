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
// No CI (ORG_GRADLE_PROJECT_somenteArm64=true) compila o código nativo dos
// plugins só para arm64-v8a; o whisper_cpp_flutter_plus fixa arm64 + armv7.
// Usa reflexão para não depender das classes do Android Gradle Plugin aqui.
if (providers.gradleProperty("somenteArm64").orNull == "true") {
    subprojects {
        if (name != "app") {
            afterEvaluate {
                val android = extensions.findByName("android") ?: return@afterEvaluate
                val defaultConfig = android.javaClass.getMethod("getDefaultConfig").invoke(android)
                val ndk = defaultConfig.javaClass.getMethod("getNdk").invoke(defaultConfig)
                @Suppress("UNCHECKED_CAST")
                val abis = ndk.javaClass.getMethod("getAbiFilters").invoke(ndk) as MutableSet<String>
                if ("arm64-v8a" in abis) {
                    abis.retainAll(setOf("arm64-v8a"))
                    logger.lifecycle("[$name] ABIs nativos: $abis")
                }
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
