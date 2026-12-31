import java.io.File
import java.io.FileInputStream
import java.io.IOException
import java.util.Properties
import org.gradle.api.GradleException

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val releaseSigningErrors = mutableListOf<String>()
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    if (!keystorePropertiesFile.isFile || !keystorePropertiesFile.canRead()) {
        releaseSigningErrors.add(
            "Release signing properties file '${keystorePropertiesFile.path}' is not a readable regular file."
        )
    } else {
        try {
            FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
        } catch (e: IOException) {
            releaseSigningErrors.add(
                "Failed to read release signing properties file '${keystorePropertiesFile.path}' (${e.javaClass.simpleName})."
            )
        }
    }
}

fun resolveSigningSetting(propertyKey: String, envKey: String): String? =
    keystoreProperties.getProperty(propertyKey)?.trim()?.takeIf { it.isNotEmpty() }
        ?: System.getenv(envKey)?.trim()?.takeIf { it.isNotEmpty() }

val releaseStorePath = resolveSigningSetting("storeFile", "PAWS_KEYSTORE_PATH")
val releaseStorePassword = resolveSigningSetting("storePassword", "PAWS_KEYSTORE_PASSWORD")
val releaseKeyAlias = resolveSigningSetting("keyAlias", "PAWS_KEY_ALIAS")
val releaseKeyPassword = resolveSigningSetting("keyPassword", "PAWS_KEY_PASSWORD")

if (releaseStorePath == null) {
    releaseSigningErrors.add(
        "Missing release keystore path (storeFile in android/key.properties or PAWS_KEYSTORE_PATH env var)."
    )
}
if (releaseStorePassword == null) {
    releaseSigningErrors.add(
        "Missing release store password (storePassword in android/key.properties or PAWS_KEYSTORE_PASSWORD env var)."
    )
}
if (releaseKeyAlias == null) {
    releaseSigningErrors.add(
        "Missing release key alias (keyAlias in android/key.properties or PAWS_KEY_ALIAS env var)."
    )
}
if (releaseKeyPassword == null) {
    releaseSigningErrors.add(
        "Missing release key password (keyPassword in android/key.properties or PAWS_KEY_PASSWORD env var)."
    )
}

val releaseKeystoreFile: File? = releaseStorePath?.let { path ->
    val directFile = File(path)
    val candidate = when {
        directFile.isAbsolute -> directFile
        file(path).exists() -> file(path)
        else -> rootProject.file(path)
    }
    when {
        !candidate.exists() -> {
            releaseSigningErrors.add("Release keystore file does not exist at '${candidate.path}'.")
            null
        }
        !candidate.isFile -> {
            releaseSigningErrors.add("Release keystore path '${candidate.path}' is not a regular file.")
            null
        }
        !candidate.canRead() -> {
            releaseSigningErrors.add("Release keystore file '${candidate.path}' is not readable.")
            null
        }
        candidate.length() <= 0L -> {
            releaseSigningErrors.add("Release keystore file '${candidate.path}' is empty.")
            null
        }
        else -> candidate
    }
}

val hasReleaseSigningConfig = releaseSigningErrors.isEmpty() && releaseKeystoreFile != null

android {
    namespace = "com.example.paws_music"
    compileSdk = 37  // Required by permission_handler_android
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Intentionally retained for GitHub APK + OTA upgrade continuity; see docs/decisions/ADR-001-APPLICATION-IDENTITY.md.
        applicationId = "com.example.paws_music"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = maxOf(flutter.minSdkVersion, 26)  // Required by androidx.javascriptengine
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseSigningConfig) {
            create("release") {
                storeFile = releaseKeystoreFile
                storePassword = releaseStorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
                enableV2Signing = true
                enableV3Signing = true
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
            signingConfig = if (hasReleaseSigningConfig) {
                signingConfigs.getByName("release")
            } else {
                null
            }
        }
    }
}

// Unify versionCode across universal and split-ABI APKs so users can upgrade
// seamlessly between split-ABI and universal/OTA APKs without hitting
// INSTALL_FAILED_VERSION_DOWNGRADE (ADR-001: GitHub Releases + OTA only).
var variantPropertiesLocked = false
gradle.projectsEvaluated {
    variantPropertiesLocked = true
}
androidComponents {
    onVariants { variant ->
        val unifiedVersionCode = android.defaultConfig.versionCode ?: flutter.versionCode
        variant.outputs.forEach { output ->
            output.versionCode.set(unifiedVersionCode)
        }
        // Flutter's Gradle plugin (FlutterPlugin.kt) still runs a legacy
        // variant API callback AFTER AGP's `androidComponents.onVariants`,
        // applying per-ABI versionCode offsets (+1000/+2000/+4000) under
        // `--split-per-abi` and then realizing `compileFlutterBuild<Variant>`
        // before AGP calls `finalizeAllVariants()`. Re-applying
        // `output.versionCode` inside that task's `configureEach` runs strictly
        // between Flutter's legacy override and AGP's property lock using only
        // AGP's VariantOutput.versionCode Property API (zero deprecated AGP APIs).
        val flutterCompileTaskName =
            "compileFlutterBuild${variant.name.replaceFirstChar { it.uppercaseChar() }}"
        tasks.matching { it.name == flutterCompileTaskName }.configureEach {
            if (!variantPropertiesLocked) {
                variant.outputs.forEach { output ->
                    output.versionCode.set(unifiedVersionCode)
                }
            }
        }
    }
}

if (!hasReleaseSigningConfig) {
    val appProjectPath = path
    val releaseTaskPattern = Regex(
        "^(assemble|bundle|package|sign|install|publish|validateSigning|compileFlutterBuild).*Release.*"
    )
    val failureMessage = buildString {
        appendLine("Release signing configuration is invalid or missing. Refusing to fall back to debug signing.")
        appendLine("Validation error(s):")
        releaseSigningErrors.forEach { appendLine("  - $it") }
        appendLine("Configure release signing using one of:")
        appendLine("  1. android/key.properties with storeFile, storePassword, keyAlias, keyPassword")
        append(
            "  2. CI environment variables: PAWS_KEYSTORE_PATH, PAWS_KEYSTORE_PASSWORD, PAWS_KEY_ALIAS, PAWS_KEY_PASSWORD"
        )
    }
    gradle.taskGraph.whenReady {
        val requestedReleaseTasks = allTasks
            .filter { it.project.path == appProjectPath && releaseTaskPattern.matches(it.name) }
            .map { it.path }
        if (requestedReleaseTasks.isNotEmpty()) {
            throw GradleException(
                "$failureMessage\nBlocked release task(s): ${requestedReleaseTasks.joinToString(", ")}"
            )
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation("androidx.javascriptengine:javascriptengine:1.1.1")
    implementation("androidx.media:media:1.7.0")
    testImplementation("junit:junit:4.13.2")
}
