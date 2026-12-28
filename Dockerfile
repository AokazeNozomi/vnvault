# syntax=docker/dockerfile:1
# The pinned Linux x64 Flutter archive includes Dart 3.14.4.
FROM debian:bookworm-slim AS compiler
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl gcc libc6-dev xz-utils && rm -rf /var/lib/apt/lists/*

FROM compiler AS sdk
RUN apt-get update && apt-get install -y --no-install-recommends \
    git unzip zip libglu1-mesa && rm -rf /var/lib/apt/lists/*
ENV PATH="/opt/flutter/bin:/opt/flutter/bin/cache/dart-sdk/bin:${PATH}" \
    CI=true FLUTTER_SUPPRESS_ANALYTICS=true
RUN test "$(dpkg --print-architecture)" = amd64 && \
    curl -fsSL --retry 3 --proto '=https' \
    https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_3.50.4-stable.tar.xz \
    -o /tmp/sdk.tar.xz && \
    echo '42e2c5ae1fb14b1653570b17d5f7b30d11cc3fb412d03e695ef8150bb8abf468  /tmp/sdk.tar.xz' | sha256sum -c - && \
    tar -xJf /tmp/sdk.tar.xz -C /opt --no-same-owner && rm /tmp/sdk.tar.xz
WORKDIR /src
COPY pubspec.yaml pubspec.lock ./
COPY apps/vnvault/pubspec.yaml apps/vnvault/
COPY apps/vnvault_server/pubspec.yaml apps/vnvault_server/
COPY apps/vnvault_host/pubspec.yaml apps/vnvault_host/
COPY apps/stream_probe/pubspec.yaml apps/stream_probe/
COPY packages/vnvault_client/pubspec.yaml packages/vnvault_client/
COPY packages/selkies_dart/pubspec.yaml packages/selkies_dart/
COPY packages/gstreamer_flutter/pubspec.yaml packages/gstreamer_flutter/
RUN flutter pub get --enforce-lockfile

FROM sdk AS build
COPY packages/vnvault_client/lib/ packages/vnvault_client/lib/
COPY packages/selkies_dart/lib/ packages/selkies_dart/lib/
COPY packages/gstreamer_flutter/lib/ packages/gstreamer_flutter/lib/
COPY apps/vnvault_server/ apps/vnvault_server/
WORKDIR /src/apps/vnvault_server
RUN dart build cli --target=bin/main.dart -o dist
WORKDIR /src
COPY apps/vnvault/ apps/vnvault/
WORKDIR /src/apps/vnvault
RUN flutter build web --release --no-pub --no-web-resources-cdn

FROM compiler AS worker
COPY extensions/runtime/ /runtime/
RUN sh /runtime/build.sh /vnvault-qjs

FROM compiler AS depot-downloader
RUN apt-get update && apt-get install -y --no-install-recommends unzip && rm -rf /var/lib/apt/lists/* && \
    test "$(dpkg --print-architecture)" = amd64 && \
    curl -fsSL --retry 3 --proto '=https' \
    https://github.com/SteamRE/DepotDownloader/releases/download/DepotDownloader_3.4.0/DepotDownloader-linux-x64.zip \
    -o /tmp/depotdownloader.zip && \
    echo 'a999dec66b4850fc961bd50366696d23c2d0fad7b18790e6a5647b2f19097a53  /tmp/depotdownloader.zip' | sha256sum -c - && \
    unzip -q /tmp/depotdownloader.zip DepotDownloader -d /tmp && \
    chmod 0755 /tmp/DepotDownloader && rm /tmp/depotdownloader.zip

FROM python:3.11-slim-bookworm AS dlsite-worker
COPY extensions/dlsite_worker/requirements.txt /tmp/requirements.txt
RUN python -m pip install --no-cache-dir --only-binary=:all: \
    --target=/opt/dlsite-packages -r /tmp/requirements.txt

FROM debian:bookworm-slim AS runtime
LABEL org.opencontainers.image.source="https://github.com/AokazeNozomi/vnvault" \
      org.opencontainers.image.description="Self-hosted visual novel library server and launcher" \
      org.opencontainers.image.licenses="MIT"
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl libicu72 xdelta3 7zip innoextract python3 && rm -rf /var/lib/apt/lists/* && \
    install -d -o 1000 -g 10000 -m 0700 /data /data/artwork /data/extensions /data/inbox /data/steam /scratch
WORKDIR /opt/vnvault
COPY --from=worker /vnvault-qjs /usr/local/bin/vnvault-qjs
COPY --from=depot-downloader /tmp/DepotDownloader /usr/local/bin/DepotDownloader
COPY --from=dlsite-worker /opt/dlsite-packages/ /usr/local/lib/python3.11/dist-packages/
COPY extensions/dlsite_worker/vnvault_dlsite.py ./dlsite_worker/vnvault_dlsite.py
RUN /usr/bin/python3 -I -B -c "from dlsite_async import DlsiteAPI, PlayAPI; import bs4"
COPY extensions/index.json ./extensions/
COPY extensions/sources/ ./extensions/sources/
COPY apps/vnvault_server/migrations/ ./migrations/
COPY apps/vnvault_server/config/ ./config/
COPY --from=build /src/apps/vnvault_server/dist/bundle/ ./
COPY --from=build /src/apps/vnvault/build/web/ ./web/
ENV ADMIN_ROOT=/opt/vnvault/web LIBRARY_ROOT=/library \
    ARTWORK_CACHE_DIR=/data/artwork \
    EXTENSION_WORKER=/usr/local/bin/vnvault-qjs \
    EXTENSION_BUNDLED=/opt/vnvault/extensions EXTENSION_ROOT=/data/extensions \
    DEPOT_DOWNLOADER_BIN=/usr/local/bin/DepotDownloader \
    DEPOT_DOWNLOADER_DATA_DIR=/data/steam \
    DLSITE_WORKER_BIN=/usr/bin/python3 \
    DLSITE_WORKER_SCRIPT=/opt/vnvault/dlsite_worker/vnvault_dlsite.py \
    PYTHONDONTWRITEBYTECODE=1 \
    BUILD_DIGEST_CACHE=/data/build-digests.json \
    STORE_INBOX=/data/inbox TMPDIR=/scratch HOME=/data
USER 1000:10000
HEALTHCHECK --interval=30s --timeout=5s --start-period=30s --retries=3 \
    CMD ["curl", "-fsS", "http://127.0.0.1:8082/healthz"]
ENTRYPOINT ["/opt/vnvault/bin/main"]
CMD ["--apply-migrations"]
