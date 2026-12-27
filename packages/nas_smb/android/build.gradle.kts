group = "fr.mesnas.nas_smb"
version = "1.0"

buildscript {
    val kotlinVersion = "2.4.20"
    repositories {
        google()
        mavenCentral()
    }

    dependencies {
        classpath("com.android.tools.build:gradle:9.3.1")
        classpath("org.jetbrains.kotlin:kotlin-gradle-plugin:$kotlinVersion")
    }
}

allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

plugins {
    id("com.android.library")
}

android {
    namespace = "fr.mesnas.nas_smb"
    compileSdk = 36

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    sourceSets {
        getByName("main") {
            java.srcDirs("src/main/kotlin")
        }
        getByName("test") {
            java.srcDirs("src/test/kotlin")
        }
    }

    defaultConfig {
        minSdk = 26
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    // SMB 2/3 (jamais SMB1 : smbj ne l'implémente pas).
    implementation("com.hierynomus:smbj:0.14.0")
    // Conflit BouncyCastle / Android : Android embarque un fournisseur JCA "BC"
    // amputé (pas de MD4, nécessaire à NTLM). On n'utilise PAS ce fournisseur :
    // smbj est configuré avec BCSecurityProvider, qui appelle directement l'API
    // "légère" de cette copie de BouncyCastle, sans passer par java.security.
    // On ne remplace jamais le fournisseur "BC" du système (ça casserait
    // l'Android Keystore et TLS).
    implementation("org.bouncycastle:bcprov-jdk18on:1.80")
    // Énumération des partages (NetShareEnum via SRVSVC), absente de smbj.
    implementation("com.rapid7.client:dcerpc:0.12.13") {
        exclude(group = "com.hierynomus", module = "smbj")
    }
    implementation("androidx.work:work-runtime:2.10.1")
    implementation("androidx.core:core:1.16.0")

    testImplementation("junit:junit:4.13.2")
}
