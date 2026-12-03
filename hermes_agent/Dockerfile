ARG BUILD_VERSION=dev
ARG BUILD_ARCH=amd64
# Pinned by tag AND multi-arch index digest (v0.23.6, index resolved 2026-12-02).
# Bump both together. Override with --build-arg HERMES_IMAGE=...
ARG HERMES_IMAGE=nousresearch/hermes-agent:v0.23.6@sha256:0baca7f8fc79c3cac0b06d3537e8d2e98b5ee1283f2d7d73a763d42cabfa579b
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

# The Webapp bundle -- the process that actually listens on 9120 -- is built
# from source on demand, and the repo's preinstall hook refuses any pnpm other
# than the exact one pinned in pm/lock.json. Ship that pnpm (and node on PATH)
# so `hermes webapp` can build the bundle itself at startup.
ARG PNPM_VERSION=12.15.0
ENV PATH=/opt/hermes/tools/node-26.12.1-linux-arm64/bin:${PATH}
RUN set -eu; \
    NPM_BIN="$(command -v npm || true)"; \
    if [ -z "${NPM_BIN}" ]; then \
      NPM_BIN=/opt/hermes/tools/node-26.12.1-linux-arm64/lib/node_modules/npm/bin/npm-cli.js; \
    fi; \
    node "${NPM_BIN}" install -g "pnpm@${PNPM_VERSION}"; \
    pnpm --version

LABEL \
  io.hass.version="${BUILD_VERSION}" \
  io.hass.type="app" \
  io.hass.arch="${BUILD_ARCH}"

ENV HERMES_HOME=/data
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
