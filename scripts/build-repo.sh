#!/usr/bin/env bash
set -euo pipefail

FEDORA_RELEASE="${FEDORA_RELEASE:-45}"
REPO_OWNER="${REPO_OWNER:-lavx}"
REPO_NAME="${REPO_NAME:-plasma-mirror-panel-rpm}"
FORCE_BUILD="${FORCE_BUILD:-false}"

WORK_DIR="${WORK_DIR:-/work}"
OUT_DIR="${OUT_DIR:-/out}"
SITE_DIR="${OUT_DIR}/site"
ARCH_DIR="${SITE_DIR}/fedora/${FEDORA_RELEASE}/x86_64"
PAGES_BASE_URL="https://${REPO_OWNER}.github.io/${REPO_NAME}"
MANIFEST_URL="${PAGES_BASE_URL}/fedora/${FEDORA_RELEASE}/x86_64/manifest.json"
KEY_FILENAME="RPM-GPG-KEY-${REPO_OWNER}-plasma-mirror"

TOPDIR="/tmp/rpmbuild"
GNUPG_TMP="/tmp/gnupg"
PASS_TMP="/tmp/gpg-pass"

cleanup() {
  if [[ -d "${GNUPG_TMP}" ]]; then
    gpgconf --homedir "${GNUPG_TMP}" --kill gpg-agent 2>/dev/null || true
    rm -rf "${GNUPG_TMP}"
  fi
  rm -f "${PASS_TMP}" /root/.rpmmacros
  rm -rf "${TOPDIR}"
}
trap cleanup EXIT

mkdir -p "${OUT_DIR}"

echo "=== Installing RPM build and signing prerequisites ==="
dnf -y -q install \
  dnf5-plugins \
  rpm-build \
  rpmdevtools \
  rpm-sign \
  gnupg2 \
  createrepo_c \
  python3 \
  curl

DNF_REPOS=(--disablerepo='*' --enablerepo='fedora,updates,fedora-source,updates-source')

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
      printf 'built=false\n' > "${OUT_DIR}/build-status.env"
      exit 0
    fi
  else
    echo "No existing live manifest at ${MANIFEST_URL}; proceeding with build."
  fi
fi

if [[ -z "${GPG_PRIVATE_KEY:-}" || -z "${GPG_PASSPHRASE:-}" ]]; then
  echo "GPG_PRIVATE_KEY and GPG_PASSPHRASE must be set when building packages." >&2
  exit 1
fi

rm -rf "${SITE_DIR}"
mkdir -p "${ARCH_DIR}" "${TOPDIR}"/{BUILD,BUILDROOT,RPMS,SOURCES,SPECS,SRPMS,SRPMS-upstream}

echo "=== Installing build dependencies ==="
dnf -y "${DNF_REPOS[@]}" builddep plasma-workspace plasma-desktop

echo "=== Downloading upstream SRPMs ==="
dnf download --source --destdir="${TOPDIR}/SRPMS-upstream" \
  "${DNF_REPOS[@]}" plasma-workspace plasma-desktop

rpm -ivh --define "_topdir ${TOPDIR}" "${TOPDIR}/SRPMS-upstream/"*.src.rpm
cp -f "${WORK_DIR}/patches/"*.patch "${TOPDIR}/SOURCES/"

echo "=== Injecting panel mirroring patches into specs ==="
python3 - <<'PY' "${TOPDIR}/SPECS"
from pathlib import Path
import re
import sys

specs_dir = Path(sys.argv[1])

def patch_spec(spec_name: str, patch_filename: str, anchor_pattern: str) -> None:
    path = specs_dir / spec_name
    text = path.read_text()
    text, n_rel = re.subn(
        r'^(Release:\s*)([^\s%]+)(%\{\?dist\}.*)$',
        r'\g<1>\g<2>.1.mirror\g<3>',
        text,
        count=1,
        flags=re.MULTILINE,
    )
    if n_rel != 1:
        raise RuntimeError(f"Failed to update Release in {spec_name}")

    patch_line = f"Patch900:       {patch_filename}\n"
    if patch_line not in text:
        matches = list(re.finditer(anchor_pattern, text, flags=re.MULTILINE))
        if not matches:
            raise RuntimeError(f"Anchor {anchor_pattern!r} not found in {spec_name}")
        pos = matches[-1].end()
        text = text[:pos] + "\n" + patch_line.rstrip("\n") + text[pos:]
    path.write_text(text)

patch_spec("plasma-workspace.spec", "plasma-workspace-panel-mirror.patch", r'^(?:Patch\d+|Source\d+):.*$')
patch_spec("plasma-desktop.spec", "plasma-desktop-panel-mirror.patch", r'^(?:Patch\d+|Source\d+):.*$')
PY

echo "=== Building plasma-workspace RPMs ==="
rpmbuild -bb --nocheck \
  --define "_topdir ${TOPDIR}" \
  --define "debug_package %{nil}" \
  "${TOPDIR}/SPECS/plasma-workspace.spec"

echo "=== Building plasma-desktop RPMs ==="
rpmbuild -bb --nocheck \
  --define "_topdir ${TOPDIR}" \
  --define "debug_package %{nil}" \
  "${TOPDIR}/SPECS/plasma-desktop.spec"

find "${TOPDIR}/RPMS" -name '*.rpm' -exec cp -v {} "${ARCH_DIR}/" \;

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

printf 'built=true\n' > "${OUT_DIR}/build-status.env"
echo "=== Build and signing completed successfully ==="
