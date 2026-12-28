# syntax=docker/dockerfile:1

ARG DEBIAN_RELEASE=trixie
ARG MCP_VERSION=2.0.0

FROM debian:${DEBIAN_RELEASE}-slim

ARG UID=1000
ARG GID=1000
ARG MCP_VERSION=2.0.0

ENV DEBIAN_FRONTEND=noninteractive \
    PYTHONUNBUFFERED=1 \
    PATH="/opt/venv/bin:$PATH"

# Install Inkscape 1.4+, system Python GTK/Cairo/SVG bindings, and headless graphics tools
# (No PPA, no build-essential, no *-dev headers needed thanks to Debian Trixie + manylinux wheels)
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates \
    inkscape \
    python3 \
    python3-pip \
    python3-venv \
    python3-gi \
    python3-cairo \
    python3-lxml \
    python3-numpy \
    python3-scour \
    python3-cssselect \
    python3-pil \
    potrace \
    ghostscript \
    poppler-utils \
    imagemagick \
    && apt-get clean && rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/*

# Create venv inheriting Debian's prebuilt gi/cairo/lxml/numpy bindings and install inkscape-mcp
RUN python3 -m venv --system-site-packages /opt/venv \
    && /opt/venv/bin/pip install --no-cache-dir --upgrade pip \
    && /opt/venv/bin/pip install --no-cache-dir "inkscape-mcp==${MCP_VERSION}"

# Create non-root runtime user and shared workspace / asset mount points
RUN groupadd -g ${GID} inkscape \
    && useradd -m -u ${UID} -g ${GID} -d /home/inkscape inkscape \
    && mkdir -p /workspace /data/assets /home/inkscape \
    && chown -R inkscape:inkscape /workspace /data/assets /home/inkscape

USER inkscape
WORKDIR /workspace

ENTRYPOINT ["inkscape-mcp"]
CMD ["--mode", "stdio"]
