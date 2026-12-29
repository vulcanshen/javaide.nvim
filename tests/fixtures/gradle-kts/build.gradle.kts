plugins { application }
repositories { mavenCentral() }
java { sourceCompatibility = JavaVersion.VERSION_21 }
application { mainClass.set("demo.App") }
dependencies {
  implementation("com.google.code.gson:gson:2.11.0")
  testImplementation("org.junit.jupiter:junit-jupiter:5.11.4")
  testRuntimeOnly("org.junit.platform:junit-platform-launcher")
}
tasks.test { useJUnitPlatform() }
