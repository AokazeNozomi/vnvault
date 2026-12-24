#!/usr/bin/env bash
# Invoked inside the isolated container by check_server.dart.
set -euo pipefail
export DB_PASSWORD="$POSTGRES_PASSWORD"
unset POSTGRES_PASSWORD
mkdir -p /tmp/server /tmp/client "$LIBRARY_ROOT/JP/Example"
touch "$LIBRARY_ROOT/JP/Example/start.exe"
# Build the two Dart packages without a Flutter SDK inside the container.
for package in server client; do
  cd "/tmp/$package"
  sed '/^resolution:/d' "/$package/pubspec.yaml" > pubspec.yaml
  cp -r "/$package/lib" .
  dart pub get | tail -3
done
cp -r /client/tool /tmp/client/
cd /tmp/server
cp -r /server/{bin,config,migrations,test} .
dart test test/library_test.dart --reporter expanded
dart build cli --target=bin/main.dart -o dist
for run in 1 2; do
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
  (cd /tmp/client && dart run tool/check_library.dart "$run")
  kill -TERM "$server_pid"
  wait "$server_pid" || test "$?" -eq 143
  touch "$LIBRARY_ROOT/JP/Example/Example.exe"
done
