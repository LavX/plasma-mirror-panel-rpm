#!/usr/bin/env bash
set -euo pipefail

FEDORA_RELEASE="${FEDORA_RELEASE:-45}"
REPO_OWNER="${REPO_OWNER:-lavx}"
REPO_NAME="${REPO_NAME:-plasma-mirror-panel-rpm}"
UPSTREAM_WS_EVR="${UPSTREAM_WS_EVR:?UPSTREAM_WS_EVR must be set}"
UPSTREAM_DT_EVR="${UPSTREAM_DT_EVR:?UPSTREAM_DT_EVR must be set}"

IN_DIR="${IN_DIR:-/in/rpms}"
OUT_DIR="${OUT_DIR:-/out}"
SITE_DIR="${OUT_DIR}/site"
ARCH_DIR="${SITE_DIR}/fedora/${FEDORA_RELEASE}/x86_64"
PAGES_BASE_URL="https://${REPO_OWNER}.github.io/${REPO_NAME}"
KEY_FILENAME="RPM-GPG-KEY-${REPO_OWNER}-plasma-mirror"

GNUPG_TMP="/tmp/gnupg"
PASS_TMP="/tmp/gpg-pass"

cleanup() {
  if [[ -d "${GNUPG_TMP}" ]]; then
    gpgconf --homedir "${GNUPG_TMP}" --kill gpg-agent 2>/dev/null || true
    rm -rf "${GNUPG_TMP}"
  fi
  rm -f "${PASS_TMP}" /root/.rpmmacros
}
trap cleanup EXIT

if [[ -z "${GPG_PRIVATE_KEY:-}" || -z "${GPG_PASSPHRASE:-}" ]]; then
  echo "GPG_PRIVATE_KEY and GPG_PASSPHRASE must be set." >&2
  exit 1
fi

echo "=== Installing signing and createrepo tools ==="
dnf -y -q install rpm-sign gnupg2 createrepo_c python3

rm -rf "${SITE_DIR}"
mkdir -p "${ARCH_DIR}"
cp -v "${IN_DIR}"/*.rpm "${ARCH_DIR}/"

echo "=== Configuring GPG signing environment ==="
rm -rf "${GNUPG_TMP}" "${PASS_TMP}"
mkdir -p "${GNUPG_TMP}"
chmod 700 "${GNUPG_TMP}"
printf '%s\n' "allow-loopback-pinentry" > "${GNUPG_TMP}/gpg-agent.conf"
chmod 600 "${GNUPG_TMP}/gpg-agent.conf"
printf '%s' "${GPG_PASSPHRASE}" > "${PASS_TMP}"
chmod 600 "${PASS_TMP}"

printf '%s\n' "${GPG_PRIVATE_KEY}" | gpg --homedir "${GNUPG_TMP}" --batch --import

KEY_FPR="$(gpg --homedir "${GNUPG_TMP}" --list-secret-keys --with-colons | awk -F: '/^fpr:/{print $10; exit}')"
if [[ -z "${KEY_FPR}" ]]; then
  echo "Failed to determine imported GPG key fingerprint" >&2
  exit 1
fi
echo "Using signing key fingerprint: ${KEY_FPR}"

cat > /root/.rpmmacros <<EOF
%_openpgp_sign gpg
%_gpg_name ${KEY_FPR}
%_gpg_path ${GNUPG_TMP}
%_gpg_digest_algo sha256
%_gpg_sign_cmd_extra_args --batch --pinentry-mode loopback --passphrase-file ${PASS_TMP}
EOF

echo "=== Signing RPM packages and verifying signatures ==="
rpmsign --addsign "${ARCH_DIR}"/*.rpm

gpg --homedir "${GNUPG_TMP}" --armor --export "${KEY_FPR}" > "${SITE_DIR}/${KEY_FILENAME}"
rpm --import "${SITE_DIR}/${KEY_FILENAME}"

for rpm_file in "${ARCH_DIR}"/*.rpm; do
  verify_out="$(rpm -K "${rpm_file}")"
  echo "${verify_out}"
  if [[ "${verify_out}" != *"digests signatures OK"* ]]; then
    echo "RPM signature verification failed for ${rpm_file}" >&2
    exit 1
  fi
done

echo "=== Generating DNF repository metadata and signing repomd.xml ==="
createrepo_c --checksum sha256 "${ARCH_DIR}"
gpg --homedir "${GNUPG_TMP}" \
  --batch --yes --pinentry-mode loopback --passphrase-file "${PASS_TMP}" \
  --digest-algo SHA256 --default-key "${KEY_FPR}" \
  --detach-sign --armor \
  --output "${ARCH_DIR}/repodata/repomd.xml.asc" \
  "${ARCH_DIR}/repodata/repomd.xml"

gpg --homedir "${GNUPG_TMP}" --verify "${ARCH_DIR}/repodata/repomd.xml.asc" "${ARCH_DIR}/repodata/repomd.xml"

cat > "${SITE_DIR}/lavx-plasma-mirror.repo" <<EOF
[lavx-plasma-mirror]
name=LavX Plasma Mirror Panel (Fedora \$releasever - \$basearch)
baseurl=${PAGES_BASE_URL}/fedora/\$releasever/\$basearch/
enabled=1
gpgcheck=1
repo_gpgcheck=1
gpgkey=${PAGES_BASE_URL}/${KEY_FILENAME}
priority=50
EOF

python3 - <<'PY' "${ARCH_DIR}" "${UPSTREAM_WS_EVR}" "${UPSTREAM_DT_EVR}" "${KEY_FPR}"
from datetime import datetime, timezone
from pathlib import Path
import json
import sys

arch_dir = Path(sys.argv[1])
rpms = sorted(p.name for p in arch_dir.glob("*.rpm"))
manifest = {
    "plasma_workspace": sys.argv[2],
    "plasma_desktop": sys.argv[3],
    "gpg_fingerprint": sys.argv[4],
    "built_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "packages": rpms,
}
(arch_dir / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
PY

touch "${SITE_DIR}/.nojekyll"
python3 - <<'PY' "${SITE_DIR}" "${ARCH_DIR}" "${PAGES_BASE_URL}" "${KEY_FILENAME}" "${UPSTREAM_WS_EVR}" "${UPSTREAM_DT_EVR}" "${KEY_FPR}"
from pathlib import Path
import html
import sys

site_dir = Path(sys.argv[1])
arch_dir = Path(sys.argv[2])
base_url = sys.argv[3]
key_file = sys.argv[4]
ws_evr = sys.argv[5]
dt_evr = sys.argv[6]
fpr = sys.argv[7]

items = "\n".join(
    f'<li><a href="fedora/45/x86_64/{html.escape(p.name)}">{html.escape(p.name)}</a></li>'
    for p in sorted(arch_dir.glob("*.rpm"))
)

(site_dir / "index.html").write_text(f"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>LavX Plasma Mirror Panel RPM Repository</title>
<style>
body {{ font-family: system-ui, sans-serif; max-width: 760px; margin: 2rem auto; padding: 0 1rem; line-height: 1.5; }}
pre {{ background: #f4f4f6; padding: 0.9rem; overflow-x: auto; border-radius: 6px; }}
code {{ font-family: monospace; }}
</style>
</head>
<body>
<h1>Plasma Mirror Panel RPM Repository (Fedora 45)</h1>
<p>Automated GPG-signed builds of <code>plasma-workspace</code> ({html.escape(ws_evr)}) and <code>plasma-desktop</code> ({html.escape(dt_evr)}) with opt-in multi-screen panel mirroring.</p>
<h2>Enable Repository</h2>
<pre>sudo rpm --import {html.escape(base_url)}/{html.escape(key_file)}
sudo curl -fsSL -o /etc/yum.repos.d/lavx-plasma-mirror.repo {html.escape(base_url)}/lavx-plasma-mirror.repo
sudo dnf upgrade --refresh 'plasma-*' 'kwin*' 'libplasma*'</pre>
<p><strong>GPG Fingerprint:</strong> <code>{html.escape(fpr)}</code></p>
<h2>Packages</h2>
<ul>
{items}
</ul>
</body>
</html>
""")
PY

echo "=== Signing and Pages site generation completed ==="
