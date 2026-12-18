# cargo-chef builds the dependencies in a layer of their own, which depends only on
# Cargo.toml and Cargo.lock: a change to src reuses it from the build cache.
FROM lukemathwalker/cargo-chef:latest-rust-1-trixie AS chef
WORKDIR /build

FROM chef AS planner
COPY Cargo.toml Cargo.lock ./
COPY src ./src
RUN cargo chef prepare --recipe-path recipe.json

FROM chef AS build
COPY --from=planner /build/recipe.json recipe.json
RUN cargo chef cook --release --locked --recipe-path recipe.json
COPY Cargo.toml Cargo.lock ./
COPY src ./src
RUN cargo build --release --locked

FROM debian:trixie-slim

ARG N_M3U8DL_RE_VERSION=v0.6.0-beta
ARG N_M3U8DL_RE_ASSET=N_m3u8DL-RE_v0.6.0-beta_linux-x64_20260629.tar.gz
ARG DENO_VERSION=v2.9.9

# libicu76 is needed by N_m3u8DL-RE (.NET); do not rely on ffmpeg pulling it in.
# tini runs as PID 1 so that SIGTERM from "docker stop" reaches the program and
# the child processes (yt-dlp, ffmpeg) are reaped.
# deno is the JavaScript runtime that yt-dlp needs for YouTube.
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates ffmpeg libicu76 tini curl unzip \
    && mkdir -p /opt/n-m3u8dl-re /opt/deno \
    && curl -fsSL "https://github.com/nilaoda/N_m3u8DL-RE/releases/download/${N_M3U8DL_RE_VERSION}/${N_M3U8DL_RE_ASSET}" \
        | tar -xz -C /opt/n-m3u8dl-re \
    && curl -fsSL -o /tmp/deno.zip "https://github.com/denoland/deno/releases/download/${DENO_VERSION}/deno-x86_64-unknown-linux-gnu.zip" \
    && unzip -q /tmp/deno.zip -d /opt/deno \
    && rm /tmp/deno.zip \
    && apt-get purge -y --auto-remove curl unzip \
    && rm -rf /var/lib/apt/lists/* \
    # World-writable so that a container started with any --user can run
    # N_m3u8DL-RE, which creates its Logs folder next to the executable.
    && chmod 0777 /opt/n-m3u8dl-re \
    # For the temporary files of N_m3u8DL-RE and videos.staging_path. N_m3u8DL-RE
    # deletes its empty temporary directory and then every empty parent directory
    # and fails if it cannot; the .keep file stops it here, before /var/cache.
    && mkdir -p /var/cache/release-notifier \
    && touch /var/cache/release-notifier/.keep \
    && chmod 0777 /var/cache/release-notifier

# yt-dlp has its own step: BuildKit re-checks the remote file on every build, so the
# newest release is picked up even when the layers above come from the build cache.
# The directory is world-writable so that "yt-dlp --update" works with any --user.
ADD --chmod=0755 https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp_linux /opt/yt-dlp/yt-dlp
RUN chmod 0777 /opt/yt-dlp

# No symlinks: the update and the Logs folder work relative to the real executable path.
# deno needs a writable cache directory, but HOME is not writable for an arbitrary --user.
# RELEASE_NOTIFIER_STAGING_PATH is used if the config.yml sets no videos.staging_path.
ENV PATH="/opt/yt-dlp:/opt/n-m3u8dl-re:/opt/deno:${PATH}" \
    DENO_DIR=/tmp/deno \
    XDG_CACHE_HOME=/tmp/.cache \
    RELEASE_NOTIFIER_STAGING_PATH=/var/cache/release-notifier/staging

COPY --from=build /build/target/release/release-notifier-qbittorrent-integration /usr/local/bin/release-notifier-qbittorrent-integration

WORKDIR /config

# Unhealthy if no run has started or finished for an hour; the README explains the maximum age.
HEALTHCHECK --interval=1m --timeout=10s --start-period=1m \
    CMD ["release-notifier-qbittorrent-integration", "--health-check", "1h"]

ENTRYPOINT ["tini", "--", "release-notifier-qbittorrent-integration"]
