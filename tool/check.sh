#!/usr/bin/env bash
set -e
cd "$(dirname "$0")/.."
echo "== 1/4 UI audit =="
flutter test test/ui_audit_test.dart
echo "== 2/4 analyze =="
flutter analyze
echo "== 3/4 tests =="
flutter test test/game_logic_test.dart test/models_test.dart test/vault_controller_test.dart \
  test/vault_flows_test.dart test/secret_hold_test.dart test/release_config_test.dart test/transfer_flow_test.dart test/ci_config_test.dart test/premium_ui_test.dart
echo "== 4/4 Kotlin core (crypto, storage, migration, backup, panic detector) =="
if find "${GRADLE_MODULES:-$HOME/.gradle/caches/modules-2/files-2.1}/org.jetbrains.kotlin/kotlin-compiler-embeddable/2.2.20" -name '*.jar' 2>/dev/null | grep -q .; then
  bash tool/kotlin_test.sh
else
  echo "(skipped: Kotlin compiler jars not in the Gradle cache on this machine)"
fi
echo "== ALL GREEN =="
