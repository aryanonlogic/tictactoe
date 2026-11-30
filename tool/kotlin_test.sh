#!/usr/bin/env bash
# Compiles and runs the pure-JVM Kotlin core tests (crypto, vault storage, migration, backup, panic detector)
# without Gradle / aapt2 / any APK build. Needs the Kotlin compiler jars from the Gradle cache and JUnit 4.
set -e
cd "$(dirname "$0")/.."
M=${GRADLE_MODULES:-$HOME/.gradle/caches/modules-2/files-2.1}
K=org.jetbrains.kotlin
j() { find "$M/$1" -name "$2" | head -1; }
KC="$(j $K/kotlin-compiler-embeddable/2.2.20 '*.jar'):$(j $K/kotlin-stdlib/2.2.20 'kotlin-stdlib-2.2.20.jar'):$(j $K/kotlin-script-runtime/2.2.20 '*.jar'):$(j $K/kotlin-reflect/1.6.10 '*.jar'):$(j $K/kotlin-daemon-embeddable/2.2.20 '*.jar'):$(j org.jetbrains.intellij.deps/trove4j/1.0.20200330 '*.jar'):$(j org.jetbrains/annotations/13.0 '*.jar'):$(j org.jetbrains.kotlinx/kotlinx-coroutines-core-jvm/1.8.0 '*.jar')"
STD="$(j $K/kotlin-stdlib/2.2.20 'kotlin-stdlib-2.2.20.jar')"
LIBS=${TEST_LIBS:-/tmp/ttt-test-libs}
mkdir -p "$LIBS" /tmp/ttt-kt-out
for u in https://repo1.maven.org/maven2/junit/junit/4.13.2/junit-4.13.2.jar https://repo1.maven.org/maven2/org/hamcrest/hamcrest-core/1.3/hamcrest-core-1.3.jar; do
  [ -f "$LIBS/$(basename "$u")" ] || curl -sfL -o "$LIBS/$(basename "$u")" "$u"
done
D=android/app/src
java -Xmx900m -cp "$KC" org.jetbrains.kotlin.cli.jvm.K2JVMCompiler -no-stdlib -no-reflect \
  -cp "$STD:$LIBS/junit-4.13.2.jar:$LIBS/hamcrest-core-1.3.jar" -d /tmp/ttt-kt-out \
  $D/main/kotlin/com/lucenq/tictactoe/Crypto.kt $D/main/kotlin/com/lucenq/tictactoe/Store.kt \
  $D/main/kotlin/com/lucenq/tictactoe/Backup.kt $D/main/kotlin/com/lucenq/tictactoe/Transfer.kt \
  $D/test/kotlin/com/lucenq/tictactoe/VaultCoreTest.kt $D/test/kotlin/com/lucenq/tictactoe/LegacyBackupWriter.kt \
  $D/test/kotlin/com/lucenq/tictactoe/TransferTest.kt $D/test/kotlin/com/lucenq/tictactoe/ScaleTest.kt
java -Xmx700m -cp "/tmp/ttt-kt-out:$STD:$LIBS/junit-4.13.2.jar:$LIBS/hamcrest-core-1.3.jar" \
  org.junit.runner.JUnitCore com.lucenq.tictactoe.VaultCoreTest com.lucenq.tictactoe.TransferTest
# 9 GB through export + import in a JVM with a 64 MB heap: proves constant memory
java -Xmx64m -cp "/tmp/ttt-kt-out:$STD:$LIBS/junit-4.13.2.jar:$LIBS/hamcrest-core-1.3.jar" \
  org.junit.runner.JUnitCore com.lucenq.tictactoe.ScaleTest
