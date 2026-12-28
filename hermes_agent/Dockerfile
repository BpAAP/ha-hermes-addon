ARG BUILD_VERSION=dev
ARG BUILD_ARCH=amd64
# Pinned by tag AND multi-arch index digest (v1.1.2, index resolved 2026-12-28).
# Bump both together. Override with --build-arg HERMES_IMAGE=...
ARG HERMES_IMAGE=nousresearch/hermes-agent:v1.1.2@sha256:9f8dd7b15c93167a77a9fc0b72eca822d1ff35c322f5cdd0381c3bb18ca3d312
FROM ${HERMES_IMAGE}

ARG BUILD_VERSION
ARG BUILD_ARCH

RUN apt-get update \
    && apt-get install -y --no-install-recommends curl ca-certificates nginx \
    && rm -rf /var/lib/apt/lists/* \
    && mkdir -p /run/nginx

# ttyd is only executed when the user opts into the web terminal, but it is
# installed as root and served through ingress, so verify it against the
# SHA256SUMS published alongside the release rather than trusting the download.
# NB: the file must keep the release asset's name (ttyd.${ARCH}), because that
# is the name SHA256SUMS lists -- renaming it makes `sha256sum -c` fail to find it.
ARG TTYD_VERSION=1.7.7
ARG TARGETARCH
RUN set -eu; \
    ARCH="$(echo "${TARGETARCH:-$(dpkg --print-architecture)}" | sed 's|arm64|aarch64|;s|amd64|x86_64|')"; \
    base="https://github.com/tsl0922/ttyd/releases/download/${TTYD_VERSION}"; \
    cd /tmp; \
    curl -fsSL --retry 3 --retry-all-errors -o "ttyd.${ARCH}" "${base}/ttyd.${ARCH}"; \
    curl -fsSL --retry 3 --retry-all-errors -o SHA256SUMS "${base}/SHA256SUMS"; \
    grep -E " ttyd\.${ARCH}\$" SHA256SUMS > ttyd.sha256; \
    sha256sum -c ttyd.sha256; \
    install -m 0755 "ttyd.${ARCH}" /usr/local/bin/ttyd; \
    rm -f "ttyd.${ARCH}" SHA256SUMS ttyd.sha256

# v1.1.2 bakes the browser-hosted Desktop (Webapp) bundle at build time into
# /opt/hermes/apps/desktop/dist-webapp, so the runtime image needs neither
# pnpm nor a hard-coded Node toolchain from this add-on.

LABEL \
  io.hass.version="${BUILD_VERSION}" \
  io.hass.type="app" \
  io.hass.arch="${BUILD_ARCH}"

ENV HERMES_HOME=/data
# Upstream defaults this to /opt/data (its VOLUME). HA mounts the persistent
# add-on data at /data, so without overriding it the built-in file tools treat
# /data/workspace as outside the safe write root.
ENV HERMES_WRITE_SAFE_ROOT=/data
# Stamped so the add-on log states which build is actually running; version
# drift between the store, the built image and the container is otherwise
# invisible and costs a debugging round trip every time.
ENV ADDON_VERSION=${BUILD_VERSION}

COPY ingress.conf /etc/nginx/nginx.conf
COPY landing.html /usr/share/nginx/html/index.html
COPY addon-run.sh /addon-run.sh
COPY run.sh /run.sh
RUN chmod a+x /run.sh /addon-run.sh

ENTRYPOINT ["/run.sh"]
