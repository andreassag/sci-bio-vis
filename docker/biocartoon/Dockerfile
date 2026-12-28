# syntax=docker/dockerfile:1

ARG RUST_VERSION=1
ARG ALPINE_VERSION=3.21
ARG BIOCARTOON_VERSION=1.2.0

FROM rust:${RUST_VERSION}-alpine${ALPINE_VERSION} AS builder
ARG BIOCARTOON_VERSION=1.2.0

RUN apk add --no-cache build-base musl-dev curl tar

WORKDIR /src
RUN curl -fsSL "https://github.com/josephrich98/biocartoon/archive/refs/tags/v${BIOCARTOON_VERSION}.tar.gz" \
    | tar -xz --strip-components=1 \
    && cd catalog \
    && cargo build --release --locked --bin biocartoon \
    && strip target/release/biocartoon

FROM alpine:${ALPINE_VERSION}
ARG UID=1000
ARG GID=1000

RUN apk add --no-cache ca-certificates libgcc \
    && addgroup -g ${GID} biocartoon \
    && adduser -D -u ${UID} -G biocartoon -h /data/cache biocartoon \
    && mkdir -p /data/cache/.cache /data/cache/.local/share /data/assets /workspace \
    && chown -R biocartoon:biocartoon /data /workspace \
    && chmod -R 1777 /data/cache

COPY --from=builder /src/catalog/target/release/biocartoon /usr/local/bin/biocartoon

USER biocartoon
WORKDIR /workspace

ENV HOME=/data/cache \
    XDG_CACHE_HOME=/data/cache/.cache \
    XDG_DATA_HOME=/data/cache/.local/share \
    PORT=8080

EXPOSE 8080

ENTRYPOINT ["biocartoon"]
CMD ["mcp", "--http", "--listen", "0.0.0.0:8080"]
