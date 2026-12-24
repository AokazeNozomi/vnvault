# Build from the repository root. Export this stage to the dedicated display
# image so the agent and its supervised processes share a PID namespace.
FROM dart:3.14.4-sdk AS builder
WORKDIR /src
COPY packages/vnvault_client/ packages/vnvault_client/
COPY apps/vnvault_host/ apps/vnvault_host/
WORKDIR /src/apps/vnvault_host
RUN sed -i '/^resolution:/d' ../../packages/vnvault_client/pubspec.yaml pubspec.yaml && \
    sed -i '/^dev_dependencies:/,$d' pubspec.yaml && \
    sed -i 's|^  vnvault_client: .*|  vnvault_client:\n    path: ../../packages/vnvault_client|' pubspec.yaml && \
    dart pub get && dart compile exe bin/agent.dart -o /vnvault-agent
FROM scratch AS artifact
COPY --from=builder /vnvault-agent /usr/local/bin/vnvault-agent
