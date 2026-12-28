# Fork notes — what differs from `diegaccio/ha-hermes-addon`

Upstream: https://github.com/diegaccio/ha-hermes-addon (MIT, last commit 2026-05-11)
This fork exists because upstream is pinned to `v2026.5.7` and has not moved since May 2026.

## Delta

| Change | Reason |
|---|---|
| Base image `v2026.5.7` → `v1.1.2`, pinned by multi-arch index digest | Upstream tag is ~7 months stale. Digest pin stops the tag moving under a rebuild. Index digest `sha256:9f8dd7b15c93167a77a9fc0b72eca822d1ff35c322f5cdd0381c3bb18ca3d312` resolves per-arch (amd64 `308bac0793…`, arm64 `b33a606561…`). |
| No runtime pnpm/Node layer (v1.1.2) | v1.1.2 builds `apps/desktop/dist-webapp` into the image, so the add-on no longer installs pnpm or hard-codes an arm64 Node tool path. |
| `HERMES_WRITE_SAFE_ROOT=/data` | Upstream's image sets `/opt/data`, which is a different (anonymous) volume under HA. The built-in file tools otherwise refuse every write under `/data`, including `/data/workspace`. |
| `hermes gateway run --no-supervise` | v1.1.x redirects a bare `gateway run` to the s6 supervised slot when it detects s6; this wrapper deliberately bypasses s6 and wants the foreground gateway. |
| `enable_terminal` default `true` → `false` | The web terminal is `ttyd -W bash -l`: a writable root shell served through ingress to any authenticated HA session. Opt in, don't ship it on. |
| `panel_admin: true` made explicit | Sidebar panel is admin-only. Explicit rather than relying on the Supervisor default. |
| ttyd download verified against published `SHA256SUMS` | Was `curl` → `chmod +x`, no verification. Upstream publishes `SHA256SUMS` for 1.7.7, so the build now fails loudly on a tampered or truncated asset (`ttyd.aarch64: OK`). |
| `HERMES_ALLOW_ROOT_GATEWAY=1` | **Blocker.** Current images refuse `hermes gateway run` as root, and HA add-ons run as root unless `user:` is declared. Without this the add-on starts and the agent exits immediately. |
| Own s6 bootstrap instead of the image entrypoint | **Blocker.** `docker/entrypoint.sh` is now a shim that calls `stage2-hook.sh` *without* putting s6's helpers on `PATH`, so it dies with `s6-setuidgid: not found`. `entrypoint-dispatch.sh` fixes PATH but hands PID 1 to `/init` and drops to the `hermes` user, which cannot read the 0600 API key or write nginx logs created as root. `run.sh` now runs `stage2-hook.sh` itself with `/command` + `/package/admin/s6/command` + `/opt/hermes/.venv/bin` on PATH, then execs `/addon-run.sh` as root. |
| YAML shim: PyYAML **or** `ruamel.yaml` | **Blocker.** v0.23.6 replaced PyYAML with `ruamel.yaml` in `/opt/hermes/.venv`, so the wrapper's `import yaml` raised `ModuleNotFoundError` at container start — after a clean build. The config merge now tries `yaml` first and falls back to `ruamel.yaml` (`typ="safe"`), tested against both. |
| `curl` / `ca-certificates` added to the apt layer | The base image has curl, but not guaranteed at the pinned tag; explicit is cheaper than a surprise. |

Unchanged on purpose: **no `map:`**, no `hassio_api`, no `homeassistant_api`, no
`privileged`/`full_access`/`host_*`/`docker_api`. The add-on cannot read `/config`
or `.storage/auth`, and it has no Supervisor token.

## Firewall / exposure

nginx listens on 9119 and allows only `127.0.0.1`, `::1`, `172.30.32.2`
(the Supervisor ingress proxy) — everything else is `deny all`. ttyd binds
`127.0.0.1:7681`. Nothing is exposed on the LAN.

The dashboard is bound to `127.0.0.1:9120` (`HERMES_DASHBOARD_HOST=127.0.0.1`),
so the dashboard's own auth gate does **not** engage — the docs require a
non-loopback bind *and* a registered auth provider. Its only protection is
ingress auth. Treat it as "anyone with an HA login can talk to the agent".

## Acceptance tests (run on the Pi, in this order)

1. `docker run --rm --platform linux/arm64 --entrypoint sh nousresearch/hermes-agent:v1.1.2 -c 'find /opt/hermes/.venv -name "*aarch64*.so" | wc -l'`
   → must be non-zero. Reportedly the published arm64 image shipped x86_64 wheels
   (issue #74554). **If this fails, stop: the fork is pointless.**
2. Add the repo → Add-on Store shows `1.1.2-1` → Install. Watch the build log for
   `ttyd.aarch64: OK`.
3. Start → logs show nginx on 9119 + gateway, and no "refused to run as root" error.
4. Ingress panel loads; `/dashboard/` renders; assets load (the May commits were
   all base-path fixes, so this is the most likely place the bump breaks).
5. `/terminal/` returns 404/403 with `enable_terminal: false`.
6. From another LAN host: `nc -zv <pi> 9119` must fail.
7. Set an API key, ask one question end-to-end.
8. Restart the add-on → `/data` survived (config, sessions).
9. `docker stats` for the add-on — expect a few hundred MB idle.

If step 4 breaks, the fix is in `ingress.conf`: the `/dashboard/` route rewrites
the served HTML to the ingress-prefixed base path, and that HTML is upstream's.

## Follow-ups not done here

- `model_provider` list is May's (`auto|openrouter|anthropic|gemini|custom`).
  v0.23.6 supports more providers; `auto` + the right key still works, but the
  dropdown is behind. Widen the `schema` list if you want the newer ones.
- Upstream publishes images faster than this fork will be updated. Consider a
  scheduled job that bumps `HERMES_IMAGE` + `version` when a new stable tag lands.
- `hermes update` does not apply to Docker installs — updates are new images.
