# hurunagus-omarchy

What this image is, in the order it changed. Newest first. Kept honest by being
short: the packages the base and this layer name are the machine's account of
the same thing, and they cannot be optimistic.

## 2026-12 — the Arch line

- **Arch Linux bootc + Omarchy 4, built on arch-bootc-omarchy.** The base image
  (`~/Work/arch-bootc`, rebuilt weekly) owns the immutable adaptation: bootc
  composefs-native root, systemd-boot, gated migrations and image-owned
  packages, bootc-based `omarchy update`. This image is only the Hurunagus
  delta on top of it.
- **`bootc switch`, not a reinstall.** `sudo bootc switch
  ghcr.io/wegweg7979/hurunagus-omarchy:latest` stages it; the next reboot
  lands on it. Updates stage only and never reboot the box themselves.
- **The Hurunagus look.** Nine themes (gantry, voltage, foundry, synth, prism,
  workbench, canopy, glacier, iris) with their wallpapers, the shell plugins,
  hyprglaze shader wallpapers and the Hurunagus configs, seeded into a new
  user's home from the image's own `/usr/share/hurunagus/config`.
- **Hurunagus at login and boot.** The login screen is Omarchy's greetd
  greeter (Hyprland + Quickshell); its wordmark is the Hurunagus one, shaded
  from the theme's accent like the rest of the splash. The boot splash is
  plymouth's `omarchy` theme, rebuilt into the dracut initramfs and recoloured
  to the shipped theme's background, with the same wordmark for its logo. The
  Omarchy `omarchy-splash` initramfs hook (sway + Quickshell in a busybox
  initramfs) is mkinitcpio's, not this boot chain's.
- **Batteries, on Arch's package names.** Brave (binary release at a pinned
  version), bgutil-pot for yt-dlp, edge-tts through speech-dispatcher,
  flatpak + flathub for the first-boot list, tailscale, kde-connect, libvirt
  with qemu and the default NAT network, distrobox.
- **Not here yet.** The Hurunagus apps (huruwave, hurutube, airgraph,
  huru-cam, hcal, omacontrol) and the upstream Arch packages for the desktop
  few (flea, hyprglaze, icloud-for-omarchy, radio-atlas). See
  `~/hurunagus-hyprland` for the Fedora line's changelog.
