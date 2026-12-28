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
mkdir -p "$LIBRARY_ROOT/JP/Example"
printf 'game data' > "$LIBRARY_ROOT/JP/Example/start.exe"
mkdir -p "$LIBRARY_ROOT/Patches/JP/Example/fixture"
printf 'patched data' > "$LIBRARY_ROOT/Patches/JP/Example/fixture/start.exe"
# Build the pure-Dart subset workspace against the shipped pubspec.lock.
cp /tmp/pubspec.lock /tmp/pubspec.lock.workspace
cat > /tmp/pubspec.yaml <<'EOF'
name: vnvault_server_check
publish_to: none
environment:
  sdk: ^3.14.0

workspace:
  - apps/vnvault_host
  - apps/vnvault_server
  - packages/vnvault_client
EOF
(cd /tmp && dart pub get | tail -3)
awk '
  FNR == 1 { file++; in_pkg = 0; pkg = "" }
  /^packages:$/ { in_pkg = 1; next }
  /^[a-zA-Z0-9_]+:/ { in_pkg = 0; pkg = ""; next }
  !in_pkg { next }
  /^  [a-zA-Z0-9_]+:$/ { pkg = substr($1, 1, length($1) - 1); next }
  /^      sha256: / {
    h = $2; gsub(/^"|"$/, "", h)
    if (file == 1) wsha[pkg] = h; else nsha[pkg] = h
    next
  }
  /^    source: / {
    if (file == 1) wsrc[pkg] = $2; else nsrc[pkg] = $2
    next
  }
  /^    version: / {
    v = $2; gsub(/^"|"$/, "", v)
    if (file == 1) { wver[pkg] = v }
    else if (nsrc[pkg] == "hosted") {
      checked++
      if (!(pkg in wver) || wsrc[pkg] != "hosted") {
        print "Unexpected hosted package not in workspace pubspec.lock: " pkg > "/dev/stderr"
        err = 1
      } else if (wver[pkg] != v || wsha[pkg] != nsha[pkg]) {
        print "Lockfile drift for " pkg ": resolved " v " (" nsha[pkg] "), locked " wver[pkg] " (" wsha[pkg] ")" > "/dev/stderr"
        err = 1
      }
    }
  }
  END {
    if (checked == 0) {
      print "No hosted packages verified against workspace pubspec.lock" > "/dev/stderr"
      exit 1
    }
    exit err
  }
' /tmp/pubspec.lock.workspace /tmp/pubspec.lock
(cd /tmp/apps/vnvault_host && dart compile exe bin/agent.dart -o /tmp/vnvault-agent)
cd /tmp/apps/vnvault_server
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
    (cd /tmp/packages/vnvault_client && dart run tool/check_library.dart "$run")
  fi
  if [[ "$run" == 1 ]]; then
    (cd /tmp/packages/vnvault_client && VNVAULT_TEST_BUILDS=1 VNVAULT_TEST_SAVES=1 VNVAULT_TEST_SESSIONS=1 dart test -j 1 -r expanded)
    (cd /tmp/packages/vnvault_client && dart run tool/check_agent.dart)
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
