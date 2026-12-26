#!/usr/bin/env bash
# Invoked inside the isolated container by check_server.dart.
set -euo pipefail
export DB_PASSWORD="$POSTGRES_PASSWORD"
unset POSTGRES_PASSWORD
export PUBLIC_BASE_URL=http://localhost:8082
export API_KEY_SCOPES=library.read,library.download,saves.write,sessions.control
export VNV_HOSTS="[{\"id\":\"test\",\"owner\":\"local-reader\",\"name\":\"Test\",\"endpoint\":\"wss://host.invalid/api/websockets\",\"secret\":\"$HOST_SECRET\"}]"
export ADMIN_ROOT=/tmp/web
mkdir -p "$ADMIN_ROOT"
echo 'web fixture' > "$ADMIN_ROOT/index.html"
mkdir -p /tmp/server /tmp/client "$LIBRARY_ROOT/JP/Example"
printf 'game data' > "$LIBRARY_ROOT/JP/Example/start.exe"
mkdir -p "$LIBRARY_ROOT/Patches/JP/Example/fixture"
printf 'patched data' > "$LIBRARY_ROOT/Patches/JP/Example/fixture/start.exe"
# Build the two Dart packages without a Flutter SDK inside the container.
for package in client server; do
  cd "/tmp/$package"
  src=/tmp/packages/vnvault_client
  if [[ $package == server ]]; then src=/tmp/apps/vnvault_server; fi
  sed '/^resolution:/d; s|^  vnvault_client: .*|  vnvault_client:\n    path: /tmp/client|' "$src/pubspec.yaml" > pubspec.yaml
  cp -r "$src/lib" .
  dart pub get | tail -3
done
cp -r /tmp/packages/vnvault_client/{tool,test} /tmp/client/
cd /tmp/apps/vnvault_host
sed -i '/^resolution:/d; /^dev_dependencies:/,$d; s|^  vnvault_client: .*|  vnvault_client:\n    path: /tmp/client|' pubspec.yaml
dart pub get | tail -3
dart compile exe bin/agent.dart -o /tmp/vnvault-agent
cd /tmp/server
cp -r /tmp/apps/vnvault_server/{bin,config,migrations,test} .
dart test test/library_test.dart test/broker_test.dart test/access_test.dart test/builds_test.dart --reporter expanded
dart build cli --target=bin/main.dart -o dist
for run in 1 2 external; do
  if [[ "$run" == external ]]; then
    export AUTH_MODE=external TRUSTED_PROXIES=127.0.0.1/32 EXTERNAL_ADMIN_GROUPS=operators
  fi
  : > /tmp/boot.log
  dist/bundle/bin/main --apply-migrations > /tmp/boot.log 2>&1 &
  server_pid=$!
  for _ in {1..60}; do
    grep -q 'Library scan complete' /tmp/boot.log && break
    kill -0 "$server_pid" || break
    sleep 1
  done
  if ! grep -q 'Library scan complete (1 candidates)' /tmp/boot.log; then
    cat /tmp/boot.log
    exit 1
  fi
  if [[ "$run" == external ]]; then
    dart test/access_smoke.dart
  else
    (cd /tmp/client && dart run tool/check_library.dart "$run")
  fi
  if [[ "$run" == 1 ]]; then
    (cd /tmp/client && VNVAULT_TEST_BUILDS=1 VNVAULT_TEST_SAVES=1 VNVAULT_TEST_SESSIONS=1 dart test -j 1 -r expanded)
    (cd /tmp/client && dart run tool/check_agent.dart)
    dart test/access_smoke.dart
  fi
  kill -TERM "$server_pid"
  wait "$server_pid" || test "$?" -eq 143
  touch "$LIBRARY_ROOT/JP/Example/Example.exe"
done

# Exercise the complete browser sign-in against a disposable loopback issuer.
unset TRUSTED_PROXIES EXTERNAL_ADMIN_GROUPS
AUTH_MODE=oidc OIDC_ISSUER=https://127.0.0.1:8443 \
  OIDC_CLIENT_ID=fixture OIDC_CLIENT_SECRET=fixture \
  OIDC_ADMIN_GROUPS=operators OIDC_ALLOWED_GROUPS=operators \
  dart test/access_oidc_smoke.dart
