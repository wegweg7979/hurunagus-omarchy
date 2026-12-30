#!/bin/bash

# hurunagus-omarchy build script.
#
# Runs inside the container build on top of ghcr.io/wegweg7979/arch-bootc-omarchy
# (Arch Linux bootc + Omarchy 4.6.3 with the immutable adaptations). Everything
# here is the Hurunagus delta; the base owns bootc, the Omarchy payload and the
# arch-ostree migrations/dispatchers.
#
# Phases, split so the container build can cache what is stable:
#   all   every phase in order (default)

PHASE="${1:-all}"

set -euo pipefail

HERE="$(cd "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
BUILD_ROOT="$(dirname -- "$HERE")"
SYSTEM_FILES="${BUILD_ROOT}/system_files"

die() {
    echo "error: $*" >&2
    exit 1
}

# ---------------------------------------------------------------------------
# Software additions (the Hurunagus "batteries included" set)
# ---------------------------------------------------------------------------
# Arch package names for the Fedora extras in hurunagus-hyprland's build.sh.
# Already in the Omarchy base list (so not repeated here): foot, nvim, mpv,
# yt-dlp, wl-clipboard, grim, slurp, fcitx5 stack, gnome-keyring, gcc/make/
# cmake (base-devel), nodejs, podman, docker, python, uv, cloudflared? no.
# Fedora-only entries with no Arch counterpart here: btrfsmaintenance (ext4
# default root), voxtype (no Arch package; Omedora-specific), hermes-desktop
# (stale Electron copy of the agent's own desktop app, per the inventory).
ARCH_EXTRA_PACKAGES=(
    # flatpak + first-boot system flatpak install (unit + script in system_files)
    flatpak
    # media / music visualiser
    cava
    # cloud storage mounts (Google Drive + iCloud via rclone FUSE)
    rclone
    # tailnet node agent behind Hermes Mobile
    tailscale
    # phone integration (kdeconnectd + kdeconnect-app; daemon + indicator)
    kdeconnect
    # speech-dispatcher daemon + spd-say client for the edge-tts Azure voice
    speech-dispatcher
    # containers beyond podman
    distrobox
    # VM host: x86_64 emulator + libvirt daemons + libvirt's NAT helpers.
    # Deliberately NOT the virt-manager package: org.virt_manager.virt-manager
    # is in system-flatpaks.list and the flatpak drives qemu:///system.
    qemu-system-x86
    libvirt
    virt-install
    dnsmasq
    swtpm
    edk2-ovmf
    openbsd-netcat
    # WebEngine, needed by huruwave's embedded Apple Music panel (phase 4)
    qt6-webengine
)

BRAVE_VERSION="1.101.68"
BRAVE_URL="https://github.com/brave/brave-browser/releases/download/v${BRAVE_VERSION}/brave-browser-${BRAVE_VERSION}-linux-amd64.zip"
BRAVE_SHA256="16025d66821f88489aea93993f71c5d8136b779d2cce02b4dad3e63694fc9947"

BGUTIL_VERSION="v0.8.1"
BGUTIL_URL="https://github.com/jim60105/bgutil-ytdlp-pot-provider-rs/releases/download/${BGUTIL_VERSION}"
BGUTIL_BIN_SHA256="e7c264a574fa2705b6e5dc62283a8a4e80130f27b9d7e9df44e6b09aa6151a87"
BGUTIL_PLUGIN_ZIP_SHA256="99fd83b98fa93b193d6a3b69dc74410d76e7a2b889868c54d16121cac9060344"

EDGE_TTS_VERSION="7.4.2"

# ---------------------------------------------------------------------------
# os-release rebrand
# ---------------------------------------------------------------------------
# The base ships Arch's /usr/lib/os-release and, written by Omarchy's installer,
# /etc/os-release with ID=omarchy and ID_LIKE=arch. ID and ID_LIKE stay as they
# are: Omarchy's helpers key off Arch-derived identifiers and the immutable
# distro token comes from omarchy-distro (/run/ostree-booted -> arch-ostree),
# not from os-release. Only the human-facing name changes.
rebrand_os_release() {
    echo "::group:: Rebranding os-release"
    local f=/etc/os-release

    [[ -f $f ]] || die "$f not found in the base image"

    sed -i \
        -e 's/^NAME=.*/NAME="Hurunagus Omarchy"/' \
        -e 's/^PRETTY_NAME=.*/PRETTY_NAME="Hurunagus Omarchy"/' \
        -e 's/^LOGO=.*/LOGO=hurunagus-omarchy/' \
        "$f"

    grep -q '^DEFAULT_HOSTNAME=' "$f" || echo 'DEFAULT_HOSTNAME="hurunagus"' >> "$f"
    grep -q '^VARIANT=' "$f" || echo 'VARIANT="Hurunagus Omarchy"' >> "$f"
    grep -q '^VARIANT_ID=' "$f" || echo 'VARIANT_ID=hurunagus-omarchy' >> "$f"

    grep -q '^NAME="Hurunagus Omarchy"' "$f"
    grep -q '^PRETTY_NAME="Hurunagus Omarchy"' "$f"
    grep -q '^ID=omarchy' "$f"
    grep -q '^ID_LIKE=arch' "$f"
    cat "$f"
    echo "::endgroup::"
}

# The base image ships no pacman keyring: /etc/pacman.d/gnupg is removed at
# build time and the first boot of omarchy-provision-hardware creates the
# machine's own keyring (request file /var/lib/omarchy/image/pacman-keyring).
# Build-time package installs need a populated keyring, so create one here from
# the packaged keyrings and remove it again in clean_build_state().
init_build_keyring() {
    echo "::group:: Populating the build-time pacman keyring"
    pacman-key --init
    pacman-key --populate archlinux omarchy
    echo "::endgroup::"
}

install_packages() {
    echo "::group:: Installing extra packages (${#ARCH_EXTRA_PACKAGES[@]} names)"
    pacman -Sy --noconfirm
    pacman -S --noconfirm --needed "${ARCH_EXTRA_PACKAGES[@]}"
    echo "::endgroup::"
}

# Brave Browser: the binary release (what AUR's brave-bin packages), extracted
# from Brave's own GitHub zip at a pinned version + sha256. The wrapper
# /usr/bin/brave, desktop entry and hicolor icons ship in system_files; here
# the payload lands in /opt/brave-bin and the sandbox helper gets its setuid bit.
install_brave() {
    echo "::group:: Installing Brave ${BRAVE_VERSION}"
    local zip=/tmp/brave.zip
    curl -fsSL -o "$zip" "$BRAVE_URL"
    echo "${BRAVE_SHA256}  ${zip}" | sha256sum -c -
    rm -rf /tmp/brave-extract
    mkdir -p /tmp/brave-extract
    bsdtar -xf "$zip" -C /tmp/brave-extract
    rm -rf /opt/brave-bin
    install -d -m 0755 /opt
    mv /tmp/brave-extract /opt/brave-bin
    chown -R root:root /opt/brave-bin
    chmod 0755 /opt/brave-bin/brave /opt/brave-bin/brave-browser
    chmod 4755 /opt/brave-bin/chrome-sandbox
    local size
    for size in 16 24 32 48 64 128 256; do
        [[ -f /opt/brave-bin/product_logo_${size}.png ]] || continue
        install -Dm0644 "/opt/brave-bin/product_logo_${size}.png" \
            "/usr/share/icons/hicolor/${size}x${size}/apps/brave-desktop.png"
    done
    install -Dm0644 /opt/brave-bin/LICENSE /usr/share/licenses/brave-bin/LICENSE
    rm -f "$zip"
    /usr/bin/brave --version
    echo "::endgroup::"
}

# yt-dlp PO token provider: the Rust bgutil minter as a user unit plus the
# plugin under /usr/share/yt-dlp/plugins, which /etc/yt-dlp.conf points yt-dlp
# at. Same pinned release + hashes as the Fedora line; Arch's OpenSSL 3 is what
# the binary already links (no compat package needed, unlike Fedora 45).
install_bgutil_pot() {
    echo "::group:: PO token provider (bgutil-pot ${BGUTIL_VERSION})"
    curl -fsSL -o /tmp/bgutil-pot "${BGUTIL_URL}/bgutil-pot-linux-x86_64"
    echo "${BGUTIL_BIN_SHA256}  /tmp/bgutil-pot" | sha256sum -c -
    install -Dm0755 /tmp/bgutil-pot /usr/bin/bgutil-pot
    rm -f /tmp/bgutil-pot
    /usr/bin/bgutil-pot --version

    curl -fsSL -o /tmp/bgutil-plugin.zip "${BGUTIL_URL}/bgutil-ytdlp-pot-provider-rs.zip"
    echo "${BGUTIL_PLUGIN_ZIP_SHA256}  /tmp/bgutil-plugin.zip" | sha256sum -c -
    rm -rf /usr/share/yt-dlp/plugins/bgutil-ytdlp-pot-provider
    mkdir -p /usr/share/yt-dlp/plugins/bgutil-ytdlp-pot-provider
    python3 -c 'import zipfile, sys; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])' \
        /tmp/bgutil-plugin.zip /usr/share/yt-dlp/plugins/bgutil-ytdlp-pot-provider
    rm -f /tmp/bgutil-plugin.zip
    test -f /usr/share/yt-dlp/plugins/bgutil-ytdlp-pot-provider/yt_dlp_plugins/extractor/getpot_bgutil_http.py
    echo "PO token provider installed"
    echo "::endgroup::"
}

# edge-tts vendored in a venv under /usr/lib (not pip-installed into system
# python, which a python update would strand); /usr/bin/edge-tts wraps it.
# uv is already in the Omarchy base list.
vendor_edge_tts() {
    echo "::group:: Vendoring edge-tts ${EDGE_TTS_VERSION}"
    export UV_CACHE_DIR=/tmp/uv-cache
    rm -rf /usr/lib/hurunagus/edge-tts
    uv venv --python /usr/bin/python3 /usr/lib/hurunagus/edge-tts
    uv pip install --python /usr/lib/hurunagus/edge-tts/bin/python \
        "edge-tts==${EDGE_TTS_VERSION}"
    test -x /usr/lib/hurunagus/edge-tts/bin/edge-tts
    chmod -R a+rX /usr/lib/hurunagus/edge-tts
    /usr/bin/edge-tts --version
    rm -rf "$UV_CACHE_DIR"
    echo "::endgroup::"
}

# speech-dispatcher reads its module list from speechd.conf and has no drop-in
# directory. Arch's packaged file ships every AddModule commented out and no
# DefaultModule, so append ours (module config: etc/speech-dispatcher/modules/
# edge-tts.conf in system_files; idempotent).
register_edge_tts_module() {
    echo "::group:: Registering the edge-tts speech-dispatcher module"
    local conf=/etc/speech-dispatcher/speechd.conf
    [[ -f $conf ]] || die "$conf not found (speech-dispatcher package missing?)"

    if ! grep -q '^AddModule "edge"[[:space:]]' "$conf"; then
        {
            echo ""
            echo "# Hurunagus: Azure neural voices through edge-tts (module config in modules/edge-tts.conf)."
            echo 'AddModule "edge"      "sd_generic"  "edge-tts.conf"'
            echo 'DefaultModule "edge"'
        } >> "$conf"
    fi
    grep -q '^AddModule "edge"[[:space:]]' "$conf" || die "edge module NOT registered"
    grep -q '^DefaultModule "edge"' "$conf" || die "DefaultModule edge NOT set"
    echo "::endgroup::"
}

# ---------------------------------------------------------------------------
# Hurunagus look-and-feel payload
# ---------------------------------------------------------------------------
# system_files/ carries the themes, wallpapers, shell plugins, shaders, configs,
# branding logos, font and the few system drop-ins that are distro-independent
# (sshd hardening, sysctl, default device groups, Hermes agent provisioner,
# flatpak install unit/script, libvirt default network, edge-tts module conf,
# yt-dlp.conf, bgutil-pot unit, brave wrapper + desktop entry).
# It is copied over the base root as-is. For login and boot that is the
# greeter's Hurunagus wordmark (default/splash/ui/Logo.qml, over the base's)
# and the bootc kargs (usr/lib/bootc/kargs.d/20-splash.toml: quiet splash);
# the plymouth boot splash itself is branded and rebuilt into the initramfs
# by brand_boot_splash() and rebuild_initramfs() below. SDDM does not exist
# here (greetd + Omarchy's Quickshell greeter), so the Fedora SDDM theme, and
# the rest of the Fedora-only pieces (container signature policy, btrfs
# upkeep, kernel Secure Boot cert, firewalld unit, ujust recipe), are absent.
install_system_files() {
    echo "::group:: Installing Hurunagus system files"
    [[ -d $SYSTEM_FILES ]] || die "system_files not found at $SYSTEM_FILES"

    cp -a "${SYSTEM_FILES}/." /

    # Keep the payload readable by every user: /etc/skel and
    # /usr/share/hurunagus/config are read by omarchy-hurunagus-configs and by
    # each new user's session, so a stray 0600 file (foot.ini was one) would
    # break the replay for non-root users.
    chmod -R a+rX \
        /usr/share/hurunagus \
        /usr/share/backgrounds/hurunagus \
        /usr/share/fonts/hurunagus \
        /usr/share/gnome-background-properties

    chmod 0755 \
        /usr/bin/omarchy-hurunagus-configs \
        /usr/bin/omarchy-hyprglaze \
        /usr/bin/hyprglaze-conf \
        /usr/bin/brave \
        /usr/bin/edge-tts \
        /usr/libexec/add-default-user-groups.sh \
        /usr/libexec/hermes-agent-provision.sh \
        /usr/libexec/install-system-flatpaks.sh \
        /usr/share/hurunagus/config/.config/omarchy/hooks/theme-set.d/20-gtk-dark \
        /usr/share/hurunagus/config/.hermes/scripts/fleet-probe.py
    echo "::endgroup::"
}

# Seed /etc/skel from the same payload tree so a brand-new user starts with the
# Hurunagus settings -- one source of truth, no second copy to drift (same
# contract as hurunagus-hyprland's seed_skel).
seed_skel() {
    echo "::group:: Seeding /etc/skel from the Hurunagus config payload"
    [[ -d /usr/share/hurunagus/config ]] || die "/usr/share/hurunagus/config is missing"

    local entry rel
    while IFS= read -r -d '' entry; do
        rel="${entry#/usr/share/hurunagus/config/}"
        mkdir -p "/etc/skel/$(dirname -- "${rel}")"
        rm -f "/etc/skel/${rel}"
        cp -a "$entry" "/etc/skel/${rel}"
    done < <(find /usr/share/hurunagus/config -mindepth 1 \( -type f -o -type l \) -print0)
    chown -R root:root /etc/skel
    echo "seeded $(find /usr/share/hurunagus/config -mindepth 1 \( -type f -o -type l \) | wc -l) files into /etc/skel"
    echo "::endgroup::"
}

# The payload flatpak list OmaControl's Image page reads, and the flatpak
# first-boot unit installs (single repo-root source).
install_flatpaks_list() {
    echo "::group:: Installing the payload flatpak list"
    local list="${BUILD_ROOT}/system-flatpaks.list"
    [[ -f $list ]] || die "system-flatpaks.list not found at $list"

    {
        echo "# Flatpaks this image suggests. OmaControl's Image page reads this file;"
        echo "# nothing is installed unless someone ticks it. Installs are --user."
        echo "# Format: one flatpak id per line, optional '  # summary' after it."
        cat "$list"
    } > /usr/share/hurunagus/flatpaks.list
    echo "::endgroup::"
}

cache_font() {
    echo "::group:: Caching the Hurunagus font"
    [[ -f /usr/share/fonts/hurunagus/HuruPixel-Regular.ttf ]] \
        || die "HuruPixel-Regular.ttf missing from system_files/usr/share/fonts/hurunagus"
    fc-cache -f /usr/share/fonts/hurunagus
    local family
    family="$(fc-match -f '%{family}' HuruPixel)"
    echo "HuruPixel resolves to: ${family}"
    [[ $family == *HuruPixel* ]] || die "HuruPixel not resolvable by fontconfig (got '${family}')"
    echo "::endgroup::"
}

# Login and boot look: the boot splash is plymouth's `omarchy` theme (the
# base sets Theme=omarchy in /etc/plymouth/plymouthd.conf), drawn from a
# dracut systemd initramfs. The base builds its initramfs before plymouth is
# installed, so it carries no splash at all; brand_boot_splash() puts the
# Hurunagus wordmark and the shipped theme's background into the theme, and
# rebuild_initramfs() rebuilds the initramfs with dracut's 45plymouth module
# so plymouth actually runs at boot. Upstream Omarchy's own omarchy-splash
# (sway + Quickshell) is an mkinitcpio busybox hook, not this boot chain's.
brand_boot_splash() {
    echo "::group:: Branding the boot splash (plymouth)"
    python3 "${HERE}/boot-splash-branding.py"
    # The greeter's wordmark (Logo.qml) is shipped by system_files; prove the
    # file that landed is the Hurunagus one and that Splash.qml still holds
    # the contract it was written against (aspect + accent tint).
    grep -q 'Hurunagus wordmark' /usr/share/omarchy/default/splash/ui/Logo.qml \
        || die "greeter Logo.qml is not the Hurunagus one"
    grep -q 'logo.width / 800' /usr/share/omarchy/default/splash/ui/Logo.qml \
        || die "greeter Logo.qml lacks the Hurunagus geometry"
    grep -q 'height: width \* 19 / 81' /usr/share/omarchy/default/splash/ui/Splash.qml \
        || die "Splash.qml no longer lays the logo out at the 800:188 aspect Logo.qml assumes"
    grep -q 'color: window.colors.accent' /usr/share/omarchy/default/splash/ui/Splash.qml \
        || die "Splash.qml no longer tints the logo with the theme accent"
    echo "::endgroup::"
}

# Rebuild the base's initramfs with plymouth in it. The base builds it with
# the same dracut invocation (arch-bootc build_files/initramfs.sh), before the
# Omarchy layer has installed plymouth, so 45plymouth was never included.
# What must land in the image is asserted against lsinitrd: the daemon and
# client, the omarchy theme (config, script, logo) and the systemd units that
# start plymouth in the initrd (initrd-switch-root.target.wants).
rebuild_initramfs() {
    echo "::group:: Rebuilding the initramfs with plymouth"
    command -v dracut >/dev/null || die "dracut missing (the base builds its initramfs with it)"
    local kver img listing
    kver="$(basename "$(find /usr/lib/modules -mindepth 1 -maxdepth 1 -type d | sort -V | tail -n1)")"
    [[ -n $kver && -f /usr/lib/modules/$kver/vmlinuz ]] || die "no kernel under /usr/lib/modules"
    img="/usr/lib/modules/${kver}/initramfs.img"
    dracut --force --kver "$kver" "$img"
    listing="$(lsinitrd "$img")"
    for f in \
        usr/bin/plymouthd \
        usr/bin/plymouth \
        usr/share/plymouth/themes/omarchy/omarchy.plymouth \
        usr/share/plymouth/themes/omarchy/omarchy.script \
        usr/share/plymouth/themes/omarchy/logo.png \
        usr/lib/systemd/system/initrd-switch-root.target.wants/plymouth-start.service; do
        grep -qF -- "$f" <<<"$listing" || die "initramfs is missing $f"
    done
    echo "initramfs ${kver}: plymouth + the omarchy theme present ($(du -h "$img" | cut -f1))"
    echo "::endgroup::"
}

enable_units() {
    echo "::group:: Enabling units"
    systemctl enable add-default-user-groups.service
    # First-boot system flatpak install (flatpak-system-install.service +
    # install-system-flatpaks.sh, both shipped in system_files).
    systemctl enable flatpak-system-install.service
    # tailscaled: disabled out of the box on Arch; an unconfigured daemon idles
    # at boot, so `tailscale up` stays a one-time per-host step.
    systemctl enable tailscaled.service
    # libvirt's socket-activated daemons this desktop uses (virtqemud serves
    # qemu:///system; virtnetworkd serves the NAT network); same pair as the
    # Fedora line. virtproxyd stays off.
    systemctl enable virtqemud.socket virtnetworkd.socket
    # Per-user units with WantedBy=default.target/sockets.target, enabled
    # globally so a user can opt out with `systemctl --user disable`.
    # speech-dispatcher.socket is a USER socket on Arch: enabling it lets
    # spd-say socket-activate the daemon instead of spawning it by hand.
    systemctl --global enable add-hermes-agent.service
    systemctl --global enable bgutil-pot.service
    systemctl --global enable speech-dispatcher.socket
    echo "::endgroup::"
}

verify_payload() {
    echo "::group:: Verifying the Hurunagus payload"
    local f p

    for f in \
        /usr/bin/omarchy-hurunagus-configs \
        /usr/bin/omarchy-hyprglaze \
        /usr/bin/hyprglaze-conf \
        /usr/bin/brave \
        /usr/bin/edge-tts \
        /usr/bin/bgutil-pot \
        /usr/bin/flatpak \
        /usr/bin/cava \
        /usr/bin/rclone \
        /usr/bin/tailscale \
        /usr/bin/kdeconnect-cli \
        /usr/bin/kdeconnect-indicator \
        /usr/bin/spd-say \
        /usr/bin/qemu-system-x86_64 \
        /usr/bin/virt-install \
        /usr/bin/virsh \
        /usr/bin/dnsmasq \
        /usr/share/hurunagus/theme.conf \
        /usr/share/hurunagus/flatpaks.list \
        /usr/share/hurunagus/changelog.md \
        /usr/share/plymouth/themes/omarchy/logo.png \
        /usr/share/omarchy/default/splash/ui/Logo.qml \
        /usr/lib/bootc/kargs.d/20-splash.toml \
        /usr/share/backgrounds/hurunagus/hurunagus.png \
        /usr/share/fonts/hurunagus/HuruPixel-Regular.ttf \
        /usr/share/hurunagus/config/.config/omarchy/shell.json \
        /usr/share/hurunagus/config/.config/omarchy/shell.toml \
        /usr/share/hurunagus/config/.config/omarchy/hooks/theme-set.d/20-gtk-dark \
        /usr/share/hurunagus/config/.config/omarchy/extensions/omarchy-menu.jsonc \
        /usr/share/hurunagus/config/.config/foot/foot.ini \
        /usr/share/hurunagus/config/.hermes/scripts/fleet-probe.py \
        /usr/share/omarchy/logo.svg \
        /usr/share/omarchy/icon.png \
        /usr/share/omarchy/shell/plugins/services/media/BarWidget.qml \
        /etc/skel/.config/omarchy/shell.json \
        /etc/skel/.config/omarchy/shell.toml \
        /etc/skel/.config/hypr/monitors.lua \
        /etc/ssh/sshd_config.d/00-hurunagus-ssh-hardening.conf \
        /usr/lib/sysctl.d/99-security-hardening.conf \
        /usr/libexec/add-default-user-groups.sh \
        /usr/libexec/hermes-agent-provision.sh \
        /usr/libexec/install-system-flatpaks.sh \
        /usr/lib/systemd/system/flatpak-system-install.service \
        /usr/lib/systemd/user/bgutil-pot.service \
        /etc/yt-dlp.conf \
        /etc/speech-dispatcher/modules/edge-tts.conf \
        /usr/share/yt-dlp/plugins/bgutil-ytdlp-pot-provider/yt_dlp_plugins/extractor/getpot_bgutil_http.py \
        /usr/lib/hurunagus/edge-tts/bin/edge-tts \
        /usr/share/flatpak/remotes.d/flathub.flatpakrepo \
        /etc/libvirt/qemu/networks/default.xml \
        /etc/libvirt/qemu/networks/autostart/default.xml \
        /usr/share/applications/brave-browser.desktop \
        /opt/brave-bin/brave \
        /opt/brave-bin/brave-browser; do
        [[ -e $f ]] || die "payload file missing: $f"
    done
    for f in \
        /usr/bin/omarchy-hurunagus-configs \
        /usr/bin/omarchy-hyprglaze \
        /usr/bin/hyprglaze-conf \
        /usr/bin/brave \
        /usr/bin/edge-tts \
        /usr/bin/bgutil-pot \
        /usr/libexec/add-default-user-groups.sh \
        /usr/libexec/hermes-agent-provision.sh \
        /usr/libexec/install-system-flatpaks.sh \
        /usr/share/hurunagus/config/.config/omarchy/hooks/theme-set.d/20-gtk-dark; do
        [[ -x $f ]] || die "payload script not executable: $f"
    done

    # Packages that arrive only through ARCH_EXTRA_PACKAGES, asserted by name
    # as well as by binary (a binary can come from a dependency by accident).
    pacman -Q flatpak cava rclone tailscale kdeconnect speech-dispatcher \
        distrobox qemu-system-x86 libvirt virt-install dnsmasq swtpm \
        edk2-ovmf openbsd-netcat qt6-webengine >/dev/null \
        || die "an ARCH_EXTRA_PACKAGES package is missing"

    # Brave release smoke checks: the wrapper runs the extracted browser and
    # the sandbox helper kept its setuid bit.
    [[ "$(stat -c '%a' /opt/brave-bin/chrome-sandbox)" == 4755 ]] \
        || die "brave chrome-sandbox is not setuid"
    /usr/bin/brave --version >/dev/null || die "brave does not start"
    # bgutil minter + edge-tts binaries run in this image.
    /usr/bin/bgutil-pot --version >/dev/null || die "bgutil-pot does not run"
    /usr/bin/edge-tts --version >/dev/null || die "edge-tts does not run"

    # yt-dlp must actually see the plugin through /etc/yt-dlp.conf.
    yt-dlp --config-locations /etc/yt-dlp.conf --version >/dev/null \
        || die "yt-dlp failed to read /etc/yt-dlp.conf"
    grep -q '^--plugin-dirs /usr/share/yt-dlp/plugins' /etc/yt-dlp.conf \
        || die "/etc/yt-dlp.conf lost the plugin dir line"

    for p in \
        dan.display dan.weather dan.weatherboard \
        huru.calendar huru.fleet huru.hyprglaze huru.workspaces \
        thord.powerprofile thord.workspaces; do
        [[ -f /usr/share/hurunagus/config/.config/omarchy/plugins/$p/manifest.json ]] \
            || die "shell plugin missing manifest: $p"
        compgen -G "/usr/share/hurunagus/config/.config/omarchy/plugins/$p/*.qml" >/dev/null \
            || die "shell plugin missing QML: $p"
    done

    for p in canopy foundry gantry glacier iris prism synth voltage workbench; do
        [[ -f /usr/share/hurunagus/config/.config/omarchy/themes/$p/colors.toml ]] \
            || die "theme missing colors.toml: $p"
        [[ -n $(find "/usr/share/hurunagus/config/.config/omarchy/themes/$p" -maxdepth 2 -type l | head -1) ]] \
            || die "theme has no background symlinks: $p"
    done

    # The theme parser the hook and configs command rely on must accept the
    # payload themes on this Omarchy build.
    local mode
    mode="$(omarchy-theme-color --file \
        /usr/share/hurunagus/config/.config/omarchy/themes/gantry/colors.toml mode)"
    [[ $mode == dark ]] || die "omarchy-theme-color read mode='${mode}' from gantry"

    # The media widget is the base's 4.6.3 file with the Hurunagus scrollTitles
    # patch; prove the patch is what landed.
    grep -q 'scrollTitles' /usr/share/omarchy/shell/plugins/services/media/BarWidget.qml \
        || die "media BarWidget scrollTitles patch missing"

    # Login and boot wordmark: the plymouth logo is the 800x188 PNG the
    # branding step renders (not a stub or the base's Omarchy one), the theme
    # script carries the Hurunagus background, and the kargs add the quiet
    # splash bootc reads at install/upgrade.
    python3 -c '
import struct, sys
d = open(sys.argv[1], "rb").read(24)
sys.exit(0 if d[:8] == b"\x89PNG\r\n\x1a\n" and struct.unpack(">II", d[16:24]) == (800, 188) else 1)
' /usr/share/plymouth/themes/omarchy/logo.png \
        || die "plymouth logo.png is not the 800x188 wordmark"
    grep -q 'Hurunagus: the shipped theme' /usr/share/plymouth/themes/omarchy/omarchy.script \
        || die "plymouth theme script carries no Hurunagus background"
    grep -qE '^Window\.SetBackgroundTopColor\([0-9.]+, [0-9.]+, [0-9.]+\);$' \
        /usr/share/plymouth/themes/omarchy/omarchy.script \
        || die "plymouth theme script SetBackgroundTopColor is malformed"
    grep -qE '^Window\.SetBackgroundBottomColor\([0-9.]+, [0-9.]+, [0-9.]+\);$' \
        /usr/share/plymouth/themes/omarchy/omarchy.script \
        || die "plymouth theme script SetBackgroundBottomColor is malformed"
    grep -q '^kargs = \["quiet", "splash"\]' /usr/lib/bootc/kargs.d/20-splash.toml \
        || die "kargs.d/20-splash.toml lacks quiet splash"
    grep -q '^# hurunagus-omarchy' /usr/share/hurunagus/changelog.md \
        || die "changelog.md is not the Hurunagus Omarchy one"

    # speech-dispatcher must have the edge module as default.
    grep -q '^AddModule "edge"[[:space:]]' /etc/speech-dispatcher/speechd.conf \
        || die "speechd.conf lacks AddModule edge"
    grep -q '^DefaultModule "edge"' /etc/speech-dispatcher/speechd.conf \
        || die "speechd.conf lacks DefaultModule edge"

    # Syntax-check every deployed shell script and the Python scripts.
    for f in \
        /usr/bin/omarchy-hurunagus-configs \
        /usr/bin/omarchy-hyprglaze \
        /usr/bin/brave \
        /usr/libexec/add-default-user-groups.sh \
        /usr/libexec/hermes-agent-provision.sh \
        /usr/libexec/install-system-flatpaks.sh \
        /usr/share/hurunagus/config/.config/omarchy/hooks/theme-set.d/20-gtk-dark; do
        bash -n "$f" || die "bash -n failed: $f"
    done
    sh -n /usr/bin/edge-tts || die "sh -n failed: /usr/bin/edge-tts"
    python3 -m py_compile /usr/bin/hyprglaze-conf \
        /usr/share/hurunagus/config/.hermes/scripts/fleet-probe.py \
        || die "python scripts do not compile"
    rm -rf /usr/bin/__pycache__ /usr/share/hurunagus/config/.hermes/scripts/__pycache__

    # Units this image ships must be enabled (installed-but-disabled is silent).
    for unit in \
        add-default-user-groups.service \
        flatpak-system-install.service \
        tailscaled.service \
        virtqemud.socket \
        virtnetworkd.socket; do
        systemctl is-enabled --quiet "$unit" || die "$unit not enabled"
    done
    compgen -G "/etc/systemd/user/*.wants/add-hermes-agent.service" >/dev/null \
        || die "add-hermes-agent.service not globally enabled"
    compgen -G "/etc/systemd/user/*.wants/bgutil-pot.service" >/dev/null \
        || die "bgutil-pot.service not globally enabled"
    compgen -G "/etc/systemd/user/sockets.target.wants/speech-dispatcher.socket" >/dev/null \
        || die "speech-dispatcher.socket not globally enabled"

    echo "OK: Hurunagus payload verified"
    echo "::endgroup::"
}

# Build-time state that must not ship:
#  - /var/cache/fontconfig: fc-cache output; machine state, lint-flagged in /var.
#  - /etc/pacman.d/gnupg: the build-time keyring. The base contract is that the
#    image carries none and the first boot creates the machine's own keyring
#    (request file /var/lib/omarchy/image/pacman-keyring stays untouched).
#  - the pacman package cache and uv's cache.
clean_build_state() {
    rm -rf /etc/pacman.d/gnupg
    rm -rf /usr/lib/sysimage/cache/pacman/pkg/*
    rm -rf /root/.cache
    # Package-install hooks (systemd-tmpfiles, ldconfig, dracut, appstream)
    # leave runtime state in /run, /tmp, /var/log and /var/cache. The base
    # image ships those empty (only /run/secrets and /run/.containerenv stay);
    # bootc lint flags the rest.
    find /run -mindepth 1 -maxdepth 1 ! -name secrets ! -name .containerenv -exec rm -rf {} +
    find /tmp -mindepth 1 -maxdepth 1 -exec rm -rf {} +
    # The base image's /var holds only /var/lib/omarchy; everything else there
    # (log, cache, libvirt, containers, ...) is created at boot by tmpfiles.
    find /var -mindepth 1 -maxdepth 1 ! -name lib -exec rm -rf {} +
    find /var/lib -mindepth 1 -maxdepth 1 ! -name omarchy -exec rm -rf {} +
    [[ -f /var/lib/omarchy/image/pacman-keyring ]] \
        || die "first-boot pacman-keyring request file disappeared"
}

case "$PHASE" in
    all)
        rebrand_os_release
        init_build_keyring
        install_packages
        install_system_files
        install_brave
        install_bgutil_pot
        vendor_edge_tts
        register_edge_tts_module
        seed_skel
        install_flatpaks_list
        cache_font
        brand_boot_splash
        rebuild_initramfs
        enable_units
        verify_payload
        clean_build_state
        ;;
    *)
        die "unknown phase: $PHASE"
        ;;
esac
