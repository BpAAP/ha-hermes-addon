#!/bin/bash
set -euo pipefail

OPTIONS_FILE="/data/options.json"
HERMES_DATA_DIR="/data"
WORKSPACE_DIR="${HERMES_DATA_DIR}/workspace"
INTERNAL_API_KEY_FILE="${HERMES_DATA_DIR}/.ha_api_server_key"
HERMES_PYTHON="/opt/hermes/.venv/bin/python"

if [ ! -f "${OPTIONS_FILE}" ]; then
  echo "Missing ${OPTIONS_FILE}"
  exit 1
fi

# First line of every run: which build is actually executing. Version drift
# between the store, the built image and the running container is invisible
# otherwise, and every wrong guess costs a full rebuild cycle.
echo "[hermes-addon] build ${ADDON_VERSION:-unknown} starting"

mkdir -p "${WORKSPACE_DIR}"
mkdir -p "${HERMES_DATA_DIR}/nginx/body" "${HERMES_DATA_DIR}/nginx/proxy" "${HERMES_DATA_DIR}/nginx/fastcgi" "${HERMES_DATA_DIR}/nginx/uwsgi" "${HERMES_DATA_DIR}/nginx/scgi"

if [ ! -f "${INTERNAL_API_KEY_FILE}" ]; then
  "${HERMES_PYTHON}" - <<'PY'
from pathlib import Path
import secrets

path = Path('/data/.ha_api_server_key')
path.write_text(secrets.token_hex(32) + '\n', encoding='utf-8')
path.chmod(0o600)
PY
fi

# Desktop/Webapp access token. Read before the config merge, because the merge
# decides whether the Webapp binds to a reachable address or stays on loopback.
DESKTOP_TOKEN="$("${HERMES_PYTHON}" - <<'PY'
import json
from pathlib import Path

options = json.loads(Path('/data/options.json').read_text(encoding='utf-8'))
print((options.get('desktop_session_token') or '').strip())
PY
)"

if [ -n "${DESKTOP_TOKEN}" ]; then DESKTOP_BIND="0.0.0.0"; else DESKTOP_BIND="127.0.0.1"; fi
export DESKTOP_BIND

"${HERMES_PYTHON}" - <<'PY'
from pathlib import Path
import json
import os
import re
from io import StringIO

# Upstream moved the venv from PyYAML to ruamel.yaml; accept either so this
# survives the next swap instead of dying on ImportError at container start.
try:
    import yaml as _pyyaml

    def load_yaml(text):
        return _pyyaml.safe_load(text)

    def dump_yaml(data):
        return _pyyaml.safe_dump(data, sort_keys=False, allow_unicode=False)
except ImportError:
    try:
        from ruamel.yaml import YAML
    except ImportError as exc:
        raise SystemExit(
            "FATAL: no YAML library in /opt/hermes/.venv (need PyYAML or ruamel.yaml)"
        ) from exc

    _ruamel = YAML(typ="safe")
    _ruamel.default_flow_style = False

    def load_yaml(text):
        return _ruamel.load(text)

    def dump_yaml(data):
        stream = StringIO()
        _ruamel.dump(data, stream)
        return stream.getvalue()

home = Path('/data')
options = json.loads((home / 'options.json').read_text(encoding='utf-8'))
config_path = home / 'config.yaml'
env_path = home / '.env'

config = {}
if config_path.exists():
    loaded = load_yaml(config_path.read_text(encoding='utf-8'))
    if isinstance(loaded, dict):
        config = loaded

timezone = str(options.get('timezone') or 'UTC').strip() or 'UTC'
model_provider = str(options.get('model_provider') or 'auto').strip() or 'auto'
model_name = str(options.get('model_name') or 'google/gemini-2.5-flash').strip() or 'google/gemini-2.5-flash'
model_base_url = str(options.get('model_base_url') or '').strip()
gateway_timeout_raw = options.get('gateway_timeout')
gateway_timeout = 1800 if gateway_timeout_raw in (None, '') else int(gateway_timeout_raw)

model = config.setdefault('model', {})
model['provider'] = model_provider
model['default'] = model_name
if model_base_url:
    model['base_url'] = model_base_url
else:
    model.pop('base_url', None)

terminal = config.setdefault('terminal', {})
terminal['backend'] = 'local'
terminal['cwd'] = '/data/workspace'
terminal['timeout'] = 180
terminal['lifetime_seconds'] = 300

agent = config.setdefault('agent', {})
agent['gateway_timeout'] = gateway_timeout

display = config.setdefault('display', {})
display['compact'] = True

# v0.23.6 serves the desktop/Webapp backend from webapp.* settings; the older
# HERMES_DASHBOARD env switch alone no longer starts anything on 9120.
webapp = config.setdefault('webapp', {})
webapp['enabled'] = True
webapp['port'] = 9120
webapp['host'] = os.environ.get('DESKTOP_BIND', '127.0.0.1')

config_text = dump_yaml(config)
config_path.write_text(config_text, encoding='utf-8')

managed = {
    'TZ': timezone,
    'OPENROUTER_API_KEY': str(options.get('openrouter_api_key') or '').strip(),
    'GOOGLE_API_KEY': str(options.get('google_api_key') or '').strip(),
    'GEMINI_API_KEY': str(options.get('google_api_key') or '').strip(),
    'ANTHROPIC_API_KEY': str(options.get('anthropic_api_key') or '').strip(),
    'OPENAI_API_KEY': str(options.get('openai_api_key') or '').strip(),
}

begin = '# BEGIN HA-HERMES-ADDON'
end = '# END HA-HERMES-ADDON'
existing = ''
if env_path.exists():
    existing = env_path.read_text(encoding='utf-8')

pattern = re.compile(r'\n?# BEGIN HA-HERMES-ADDON\n.*?# END HA-HERMES-ADDON\n?', re.S)
existing = re.sub(pattern, '\n', existing).rstrip()

managed_lines = [begin]
for key, value in managed.items():
    if value:
        escaped = value.replace('\\', '\\\\').replace('"', '\\"')
        managed_lines.append(f'{key}="{escaped}"')
managed_lines.append(end)

parts = []
if existing:
    parts.append(existing)
parts.append('\n'.join(managed_lines))
env_path.write_text('\n\n'.join(parts).rstrip() + '\n', encoding='utf-8')
PY

TZ="$("${HERMES_PYTHON}" - <<'PY'
import json
from pathlib import Path

options = json.loads(Path('/data/options.json').read_text(encoding='utf-8'))
print((options.get('timezone') or 'UTC'))
PY
)"
export TZ
export HERMES_DASHBOARD=1
export HERMES_DASHBOARD_PORT=9120

export HERMES_DASHBOARD_HOST="${DESKTOP_BIND}"

if [ -n "${DESKTOP_TOKEN}" ]; then
  export HERMES_DASHBOARD_SESSION_TOKEN="${DESKTOP_TOKEN}"
  echo "[hermes-addon] webapp on 0.0.0.0:9120 with session token (desktop access enabled)"
else
  echo "[hermes-addon] webapp on 127.0.0.1:9120 only (set desktop_session_token to expose it)"
fi

export API_SERVER_ENABLED=true
export API_SERVER_HOST=127.0.0.1
export API_SERVER_KEY="$(tr -d '\r\n' < "${INTERNAL_API_KEY_FILE}")"

ENABLE_DASHBOARD_TUI="$("${HERMES_PYTHON}" - <<'PY'
import json
from pathlib import Path

options = json.loads(Path('/data/options.json').read_text(encoding='utf-8'))
print('true' if options.get('enable_dashboard_tui') else 'false')
PY
)"

ENABLE_TERMINAL="$("${HERMES_PYTHON}" - <<'PY'
import json
from pathlib import Path

options = json.loads(Path('/data/options.json').read_text(encoding='utf-8'))
print('true' if options.get('enable_terminal', True) else 'false')
PY
)"

if [ "${ENABLE_DASHBOARD_TUI}" = "true" ]; then
  export HERMES_DASHBOARD_TUI=1
fi

export ENABLE_TERMINAL

# HA add-ons run as root (config.yaml declares no `user:` mapping) and the
# Supervisor will not chown /data for us, so stay root and opt in explicitly.
export HERMES_ALLOW_ROOT_GATEWAY=1

# v0.23.6 moved bootstrap into s6-overlay, and neither stock path fits an add-on:
#   * docker/entrypoint.sh is now a shim that calls stage2-hook.sh WITHOUT
#     putting s6's helpers on PATH -> "s6-setuidgid: not found".
#   * docker/entrypoint-dispatch.sh hands PID 1 to /init and then drops to the
#     hermes user, which cannot read the 0600 API key or write the nginx logs
#     this add-on creates as root.
# So run the same bootstrap the dispatcher's non-PID-1 fallback runs, with the
# helpers on PATH, and stay root. nginx, ttyd and the gateway then start exactly
# as the pre-s6 wrapper expected.
export PATH="/command:/package/admin/s6/command:/opt/hermes/.venv/bin:${PATH}"

# stage2 drops to the unprivileged hermes user for its default-plugin,
# provider-staging and config-backup passes, while this wrapper runs the
# gateway as root. Re-own those dirs first so root-created files don't make
# the passes fail with EACCES on boot.
for d in /data/plugins /data/runtime /data/backups/config; do
  if [ -e "$d" ]; then chown -R hermes:hermes "$d" 2>/dev/null || true; fi
done

if [ -x /opt/hermes/docker/stage2-hook.sh ]; then
  /opt/hermes/docker/stage2-hook.sh \
    || echo "[hermes-addon] WARN: stage2 bootstrap returned non-zero; continuing" >&2
else
  echo "[hermes-addon] WARN: no stage2-hook.sh in image; skipping bootstrap" >&2
fi

exec /addon-run.sh
