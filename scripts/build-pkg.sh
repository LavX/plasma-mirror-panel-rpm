#!/usr/bin/env bash
set -euo pipefail

PKG="${1:?Usage: build-pkg.sh <plasma-workspace|plasma-desktop>}"
BUILD_REV="${BUILD_REV:-1}"
WORK_DIR="${WORK_DIR:-/work}"
OUT_DIR="${OUT_DIR:-/out}"
TOPDIR="/tmp/rpmbuild"
DNF_REPOS=(--disablerepo='*' --enablerepo='fedora,updates,fedora-source,updates-source')

cleanup() {
  rm -rf "${TOPDIR}"
}
trap cleanup EXIT

case "${PKG}" in
  plasma-workspace)
    PATCH_FILE="plasma-workspace-panel-mirror.patch"
    ;;
  plasma-desktop)
    PATCH_FILE="plasma-desktop-panel-mirror.patch"
    ;;
  *)
    echo "Unsupported package: ${PKG}" >&2
    exit 1
    ;;
esac

echo "=== Installing RPM build and ccache prerequisites ==="
dnf -y -q install dnf5-plugins rpm-build rpmdevtools ccache python3

export PATH="/usr/lib64/ccache:${PATH}"
export CCACHE_DIR="/ccache"
export CCACHE_MAXSIZE="1.5G"
export CCACHE_COMPRESS="1"
export CCACHE_BASEDIR="/tmp/rpmbuild/BUILD"
export CCACHE_NOHASHDIR="1"
export CCACHE_SLOPPINESS="time_macros,file_macro,include_file_mtime,pch_defines"

mkdir -p "${CCACHE_DIR}" "${OUT_DIR}/rpms" "${TOPDIR}"/{BUILD,BUILDROOT,RPMS,SOURCES,SPECS,SRPMS,SRPMS-upstream}
ccache -z

echo "=== Installing build dependencies for ${PKG} ==="
dnf -y "${DNF_REPOS[@]}" builddep "${PKG}"

echo "=== Downloading ${PKG} SRPM ==="
dnf download --source --destdir="${TOPDIR}/SRPMS-upstream" "${DNF_REPOS[@]}" "${PKG}"
rpm -ivh --define "_topdir ${TOPDIR}" "${TOPDIR}/SRPMS-upstream/"*.src.rpm
cp -f "${WORK_DIR}/patches/${PATCH_FILE}" "${TOPDIR}/SOURCES/"

echo "=== Patching ${PKG}.spec (BUILD_REV=${BUILD_REV}) ==="
python3 - <<'PY' "${TOPDIR}/SPECS/${PKG}.spec" "${PATCH_FILE}" "${BUILD_REV}"
from pathlib import Path
import re
import sys

spec_path = Path(sys.argv[1])
patch_filename = sys.argv[2]
build_rev = sys.argv[3]
text = spec_path.read_text()

text, n_rel = re.subn(
    r'^(Release:\s*)([^\s%]+)(%\{\?dist\}.*)$',
    rf'\g<1>\g<2>.{build_rev}.mirror\g<3>',
    text,
    count=1,
    flags=re.MULTILINE,
)
if n_rel != 1:
    raise RuntimeError(f"Failed to update Release in {spec_path.name}")

patch_line = f"Patch900:       {patch_filename}\n"
if patch_line not in text:
    matches = list(re.finditer(r'^(?:Patch\d+|Source\d+):.*$', text, flags=re.MULTILINE))
    if not matches:
        raise RuntimeError(f"No Source/Patch anchor found in {spec_path.name}")
    pos = matches[-1].end()
    text = text[:pos] + "\n" + patch_line.rstrip("\n") + text[pos:]

spec_path.write_text(text)
PY

echo "=== Building ${PKG} RPMs ==="
rpmbuild -bb --nocheck \
  --define "_topdir ${TOPDIR}" \
  --define "debug_package %{nil}" \
  --define "_lto_cflags %{nil}" \
  "${TOPDIR}/SPECS/${PKG}.spec"

find "${TOPDIR}/RPMS" -name '*.rpm' -exec cp -v {} "${OUT_DIR}/rpms/" \;

echo "=== ccache statistics for ${PKG} ==="
ccache -s
