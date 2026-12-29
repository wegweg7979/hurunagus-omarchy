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

# ---------------------------------------------------------------------------
# Hurunagus look-and-feel payload
# ---------------------------------------------------------------------------
# system_files/ carries the themes, wallpapers, shell plugins, shaders, configs,
# branding logos, font and the few system drop-ins that are distro-independent
# (sshd hardening, sysctl, default device groups, Hermes agent provisioner).
# It is copied over the base root as-is; the Fedora-only pieces of
# hurunagus-hyprland (SDDM theme, container signature policy, btrfs upkeep,
# kernel Secure Boot cert, firewalld unit, ujust recipe) are deliberately absent.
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
        /usr/libexec/add-default-user-groups.sh \
        /usr/libexec/hermes-agent-provision.sh \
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

# The payload flatpak list OmaControl's Image page reads (single repo-root
# source, same shape as hurunagus-hyprland).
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

enable_units() {
    echo "::group:: Enabling units"
    systemctl enable add-default-user-groups.service
    # Per-user units with WantedBy=default.target, enabled globally so a user
    # can opt out with `systemctl --user disable`.
    systemctl --global enable add-hermes-agent.service
    echo "::endgroup::"
}

verify_payload() {
    echo "::group:: Verifying the Hurunagus payload"
    local f p

    for f in \
        /usr/bin/omarchy-hurunagus-configs \
        /usr/bin/omarchy-hyprglaze \
        /usr/bin/hyprglaze-conf \
        /usr/share/hurunagus/theme.conf \
        /usr/share/hurunagus/flatpaks.list \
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
        /usr/libexec/hermes-agent-provision.sh; do
        [[ -e $f ]] || die "payload file missing: $f"
    done
    for f in \
        /usr/bin/omarchy-hurunagus-configs \
        /usr/bin/omarchy-hyprglaze \
        /usr/bin/hyprglaze-conf \
        /usr/libexec/add-default-user-groups.sh \
        /usr/libexec/hermes-agent-provision.sh \
        /usr/share/hurunagus/config/.config/omarchy/hooks/theme-set.d/20-gtk-dark; do
        [[ -x $f ]] || die "payload script not executable: $f"
    done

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

    # Syntax-check every deployed shell script and the Python probe.
    for f in \
        /usr/bin/omarchy-hurunagus-configs \
        /usr/bin/omarchy-hyprglaze \
        /usr/libexec/add-default-user-groups.sh \
        /usr/libexec/hermes-agent-provision.sh \
        /usr/share/hurunagus/config/.config/omarchy/hooks/theme-set.d/20-gtk-dark; do
        bash -n "$f" || die "bash -n failed: $f"
    done
    python3 -m py_compile /usr/bin/hyprglaze-conf \
        /usr/share/hurunagus/config/.hermes/scripts/fleet-probe.py \
        || die "python scripts do not compile"
    rm -rf /usr/bin/__pycache__ /usr/share/hurunagus/config/.hermes/scripts/__pycache__

    # Units this image ships must be enabled (installed-but-disabled is silent).
    systemctl is-enabled --quiet add-default-user-groups.service \
        || die "add-default-user-groups.service not enabled"
    compgen -G "/etc/systemd/user/*.wants/add-hermes-agent.service" >/dev/null \
        || die "add-hermes-agent.service not globally enabled"

    echo "OK: Hurunagus payload verified"
    echo "::endgroup::"
}

# fc-cache writes its caches under /var/cache/fontconfig; that directory is
# machine state, not image content (bootc lint flags files in /var). Fontconfig
# rebuilds its cache on first use from /usr/share/fonts/hurunagus.
clean_build_state() {
    rm -rf /var/cache/fontconfig
}

case "$PHASE" in
    all)
        rebrand_os_release
        install_system_files
        seed_skel
        install_flatpaks_list
        cache_font
        enable_units
        verify_payload
        clean_build_state
        ;;
    *)
        die "unknown phase: $PHASE"
        ;;
esac
