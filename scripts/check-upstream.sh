#!/usr/bin/env bash
set -euo pipefail

FEDORA_RELEASE="${FEDORA_RELEASE:-45}"
REPO_OWNER="${REPO_OWNER:-lavx}"
REPO_NAME="${REPO_NAME:-plasma-mirror-panel-rpm}"
FORCE_BUILD="${FORCE_BUILD:-false}"
OUT_DIR="${OUT_DIR:-/out}"

MANIFEST_URL="https://${REPO_OWNER}.github.io/${REPO_NAME}/fedora/${FEDORA_RELEASE}/x86_64/manifest.json"
DNF_REPOS=(--disablerepo='*' --enablerepo='fedora-source,updates-source')

mkdir -p "${OUT_DIR}"

echo "=== Installing upstream query tools ==="
dnf -y -q install dnf5-plugins curl python3

echo "=== Querying upstream Fedora ${FEDORA_RELEASE} Plasma source EVRs ==="
dnf -q "${DNF_REPOS[@]}" makecache --refresh >/dev/null
UPSTREAM_WS_EVR="$(dnf -q "${DNF_REPOS[@]}" repoquery --latest-limit=1 --qf '%{version}-%{release}\n' plasma-workspace.src | head -n 1 | tr -d '[:space:]')"
UPSTREAM_DT_EVR="$(dnf -q "${DNF_REPOS[@]}" repoquery --latest-limit=1 --qf '%{version}-%{release}\n' plasma-desktop.src | head -n 1 | tr -d '[:space:]')"

if [[ -z "${UPSTREAM_WS_EVR}" || -z "${UPSTREAM_DT_EVR}" ]]; then
  echo "Failed to resolve upstream EVRs (ws='${UPSTREAM_WS_EVR}', dt='${UPSTREAM_DT_EVR}')" >&2
  exit 1
fi

echo "Upstream plasma-workspace: ${UPSTREAM_WS_EVR}"
echo "Upstream plasma-desktop:   ${UPSTREAM_DT_EVR}"

NEEDS_BUILD="true"
if [[ "${FORCE_BUILD}" != "true" ]]; then
  if curl -fsSL "${MANIFEST_URL}" -o /tmp/live-manifest.json 2>/dev/null; then
    LIVE_MATCH="$(python3 - <<'PY' "${UPSTREAM_WS_EVR}" "${UPSTREAM_DT_EVR}"
import json, sys
try:
    m = json.load(open("/tmp/live-manifest.json"))
    print("true" if (m.get("plasma_workspace") == sys.argv[1] and m.get("plasma_desktop") == sys.argv[2]) else "false")
except Exception:
    print("false")
PY
)"
    rm -f /tmp/live-manifest.json
    if [[ "${LIVE_MATCH}" == "true" ]]; then
      echo "Published repo already matches upstream (${UPSTREAM_WS_EVR}, ${UPSTREAM_DT_EVR}); skipping rebuild."
      NEEDS_BUILD="false"
    fi
  else
    echo "No existing live manifest at ${MANIFEST_URL}; rebuild required."
  fi
fi

cat > "${OUT_DIR}/check.env" <<EOF
needs_build=${NEEDS_BUILD}
ws_evr=${UPSTREAM_WS_EVR}
dt_evr=${UPSTREAM_DT_EVR}
EOF
