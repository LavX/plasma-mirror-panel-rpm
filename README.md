# Fedora 45 Plasma Mirror Panel RPM Repository

Automated, GPG-signed Fedora 45 RPM builds of `plasma-workspace` and `plasma-desktop` carrying opt-in multi-screen panel mirroring (`Show on all screens` in Panel Settings).

## How It Works

1. A scheduled GitHub Actions workflow runs daily inside `quay.io/fedora/fedora:45`.
2. It queries Fedora's `updates-source` / `fedora-source` repositories for the latest `plasma-workspace` and `plasma-desktop` source EVRs and compares them against the published `manifest.json`.
3. When Fedora ships a new Plasma version, the workflow downloads the official SRPMs, applies the patches in `patches/`, bumps `Release` to `<base>.1.mirror.fc45`, rebuilds the binary RPMs, signs every RPM and `repodata/repomd.xml`, and publishes the DNF repository to GitHub Pages.

## Install on Fedora 45

```bash
sudo rpm --import https://lavx.github.io/plasma-mirror-panel-rpm/RPM-GPG-KEY-lavx-plasma-mirror
sudo curl -fsSL -o /etc/yum.repos.d/lavx-plasma-mirror.repo https://lavx.github.io/plasma-mirror-panel-rpm/lavx-plasma-mirror.repo
sudo dnf upgrade --refresh 'plasma-*' 'kwin*' 'libplasma*'
systemctl --user restart plasma-plasmashell.service
```

## Roll Back to Stock Fedora Packages

```bash
sudo rm -f /etc/yum.repos.d/lavx-plasma-mirror.repo
sudo dnf distro-sync --refresh 'plasma-workspace*' 'plasma-desktop*' 'libkworkspace6' 'sddm-breeze' 'sddm-wayland-plasma' 'plasma-lookandfeel-fedora'
systemctl --user restart plasma-plasmashell.service
```
