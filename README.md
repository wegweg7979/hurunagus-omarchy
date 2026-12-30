# Hurunagus Omarchy

![hurunagus](assets/hurunagus-wordmark.png)

Declarative, atomic, immutable Arch Linux with the Omarchy 4 Hyprland desktop,
Hurunagus theming and the apps I use preinstalled.

Built `FROM ghcr.io/wegweg7979/arch-bootc-omarchy:latest` (the Arch Linux bootc +
Omarchy image from [arch-bootc](https://github.com/wegweg7979/arch-bootc)) and
layered with the Hurunagus look and feel and software choices from
[hurunagus-hyprland](https://github.com/wegweg7979/hurunagus-hyprland).

- Arch Linux bootc, composefs-native, systemd-boot, weekly automatic rebuilds.
- Omarchy 4.6.3 with the immutable adaptations (bootc-based updates, gated
  migrations, image-owned packages).
- Hurunagus themes, wallpapers, shell plugins, shader wallpapers and configs.
- Pre-installed Flatpak list.

## Update

```sh
omarchy update          # stages the newest image (bootc upgrade), then reboot
```

or

```sh
sudo bootc upgrade
sudo bootc switch ghcr.io/wegweg7979/hurunagus-omarchy:latest   # first switch
```

## Login and boot look

- **Login screen** — Omarchy's greetd greeter (Hyprland + Quickshell,
  `/usr/share/omarchy/default/splash/ui/`). Its wordmark is the Hurunagus
  one (`Logo.qml`, the same 800x188 wordmark as `/usr/share/omarchy/logo.svg`),
  shaded into seven bands from the theme accent; colours come from
  `/var/lib/omarchy/login/colors`, which Omarchy writes on every theme change.
- **Boot splash** — plymouth's `omarchy` theme, on a dracut systemd initramfs.
  The base builds its initramfs before plymouth is installed, so it had no
  splash; this image rebuilds it with dracut's 45plymouth module
  (`rebuild_initramfs` in `build_files/build.sh`). `boot-splash-branding.py`
  renders the theme's `logo.png` from the same wordmark in the shipped
  theme's accent and recolours the theme script's background to its
  background, so the splash hands over to the login screen without a colour
  jump. Upstream Omarchy's `omarchy-splash` hook is an mkinitcpio busybox
  splash and is not used by this boot chain.
- **Quiet console** — `/usr/lib/bootc/kargs.d/20-splash.toml` adds `quiet
  splash`; bootc applies image kargs at install and when staging an update.
- **Changelog** — `/usr/share/hurunagus/changelog.md`.
- After a reboot, check the splash actually ran: `journalctl -b -u
  plymouth-start -u plymouth-quit` (started and quit at multi-user).

## Build

```sh
just build        # podman build -t localhost/hurunagus-omarchy:latest .
just lint         # bootc container lint
```

CI builds on push, on PRs, and weekly on Tuesdays 06:00 UTC, publishing
`:latest` plus a dated `:YYYYMMDD-<sha>` tag to GHCR.
