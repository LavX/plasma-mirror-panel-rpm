![Plasma Mirror Panel](docs/banner.png)

[![Build Fedora 45 RPMs](https://github.com/LavX/plasma-mirror-panel-rpm/actions/workflows/build-fedora-rpms.yml/badge.svg)](https://github.com/LavX/plasma-mirror-panel-rpm/actions/workflows/build-fedora-rpms.yml)
![Fedora 45 x86_64](https://img.shields.io/badge/Fedora_45-x86__64-51A2DA?style=flat-square&logo=fedora&logoColor=white)
![KDE Plasma 6](https://img.shields.io/badge/KDE_Plasma-6-1D99F3?style=flat-square&logo=kdeplasma&logoColor=white)
[![GPG-Signed DNF Repo](https://img.shields.io/badge/DNF_Repo-GPG_Signed-2EA043?style=flat-square)](https://lavx.github.io/plasma-mirror-panel-rpm/)

KDE Plasma tracks every panel per monitor, so multi-screen setups cannot keep a single shared panel across displays ([KDE Bug 446654](https://bugs.kde.org/show_bug.cgi?id=446654)). This repository patches `plasma-workspace` and `plasma-desktop` to add an opt-in **Show on all screens** toggle in Panel Settings and publishes automated, GPG-signed Fedora 45 (`x86_64`) RPMs via GitHub Pages.

## Demo

![Activating Show on all screens and automatically adding the panel when a new monitor is attached](docs/mirror-demo.webp)

## Before and After

![Before and after enabling Show on all screens across three monitors](docs/before-after.png)

## Quick Install (Fedora 45 x86_64)

```bash
sudo rpm --import https://lavx.github.io/plasma-mirror-panel-rpm/RPM-GPG-KEY-lavx-plasma-mirror
sudo curl -fsSL -o /etc/yum.repos.d/lavx-plasma-mirror.repo https://lavx.github.io/plasma-mirror-panel-rpm/lavx-plasma-mirror.repo
sudo dnf upgrade --refresh 'plasma-*' 'kwin*' 'libplasma*'
systemctl --user restart plasma-plasmashell.service
```

After `plasmashell` restarts, right-click any panel, open **Show Panel Configuration**, and enable **Show on all screens**.

## Panel Settings

<img src="docs/panel-settings.png" alt="KDE Plasma Panel Settings dialog with Show on all screens checked" width="380" />

Toggling **Show on all screens** creates live mirror panels on every connected display and cleans them up automatically when unchecked.

## What Synchronizes

- **Bidirectional widget sync:** Add, remove, reorder, or configure any widget, including System Tray applets, from any mirrored monitor. Changes propagate to the master panel and all other mirrors.
- **Geometry and appearance sync:** Edge placement, alignment, thickness, length mode, floating style, opacity, and auto-hide visibility stay matched across screens, with per-screen clamping on mixed-resolution monitors.
- **Collision suppression:** Existing non-mirror panels occupying the same edge on secondary screens hide automatically while mirroring is active, and return intact when mirroring is turned off or moved to another edge.
- **Automatic panel on new monitors:** Plugging in a brand-new display creates the mirrored panel on it automatically without manual setup, matching Windows taskbar behavior. Unplugging the primary monitor promotes the next remaining mirror cleanly, and undoing a panel deletion restores all widgets.
- **Clean configuration state:** Mirror views remain transient in memory and do not duplicate `[PlasmaViews]` entries inside `plasma-org.kde.plasma.desktop-appletsrc`.
- **Desktop scripting support:** Exposes `panel.mirrorOnAllScreens` (boolean) to Plasma layout scripts.

## How Automated Updates Work

```mermaid
flowchart LR
  A["Daily cron (05:00 UTC)"] --> B["Check Fedora updates-source EVR"]
  B --> C["Parallel ccache build in fedora:45"]
  C --> D["GPG sign RPMs and repomd.xml"]
  D --> E["Deploy GitHub Pages DNF repo"]
  E --> F["Regular dnf upgrade on host"]
```

A scheduled GitHub Actions workflow checks Fedora's `updates-source` and `fedora-source` repositories every day against the live [manifest.json](https://lavx.github.io/plasma-mirror-panel-rpm/fedora/45/x86_64/manifest.json). When Fedora ships a new `plasma-workspace` or `plasma-desktop` release, parallel `fedora:45` containers rebuild both SRPMs with `ccache`, apply [patches/](patches/), and set `Release` to `<base>.<rev>.mirror.fc45`. Because `/etc/yum.repos.d/lavx-plasma-mirror.repo` configures `priority=50`, standard `dnf upgrade` picks up patched builds once published without racing stock Fedora mirrors.

## Security and GPG Verification

Every binary RPM and `repodata/repomd.xml` metadata index is signed in an isolated `publish` job, and both `gpgcheck=1` and `repo_gpgcheck=1` are enabled in `lavx-plasma-mirror.repo`.

- **Public GPG Key:** [RPM-GPG-KEY-lavx-plasma-mirror](https://lavx.github.io/plasma-mirror-panel-rpm/RPM-GPG-KEY-lavx-plasma-mirror)
- **Fingerprint:** `C9EA67EAC346C9083498FFBA627EC47A735E3EF0`
- **Repository Index:** [lavx.github.io/plasma-mirror-panel-rpm](https://lavx.github.io/plasma-mirror-panel-rpm/)

## Roll Back to Stock Fedora Packages

```bash
sudo rm -f /etc/yum.repos.d/lavx-plasma-mirror.repo
sudo dnf distro-sync --refresh 'plasma-workspace*' 'plasma-desktop*' 'libkworkspace6' 'sddm-breeze' 'sddm-wayland-plasma' 'plasma-lookandfeel-fedora'
systemctl --user restart plasma-plasmashell.service
```

## Using the Patches on Other Distributions

Both patches target KDE Plasma 6 and live in [patches/](patches/):

- [patches/plasma-workspace-panel-mirror.patch](patches/plasma-workspace-panel-mirror.patch)
- [patches/plasma-desktop-panel-mirror.patch](patches/plasma-desktop-panel-mirror.patch)

You can apply them directly in Arch PKGBUILDs, NixOS overlays, openSUSE OBS specs, or personal COPR builds.

## FAQ

**Why maintain a separate RPM repository instead of upstream KDE packages?**
The upstream merge requests (`plasma-workspace!7528` and `plasma-desktop!4320`) were closed without being merged, so this repository tracks Fedora 45 updates directly to keep panel mirroring available.

**What happens if a Fedora Plasma update breaks one of the patches?**
If `rpmbuild` or patch application fails, the workflow aborts before `publish` and `deploy`. The previously signed packages remain live on GitHub Pages until the patch is updated, so `dnf` never receives a broken build.

**Does turning off mirroring or rolling back alter my existing panel configuration?**
No. Mirror panels exist only as runtime mirrors, suppressed secondary panels reappear when mirroring ends, and stock Plasma ignores the `mirrorOnAllScreens` key if you downgrade back to Fedora packages.
