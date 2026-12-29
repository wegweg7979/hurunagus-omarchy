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

## Build

```sh
just build        # podman build -t localhost/hurunagus-omarchy:latest .
just lint         # bootc container lint
```

CI builds on push, on PRs, and weekly on Tuesdays 06:00 UTC, publishing
`:latest` plus a dated `:YYYYMMDD-<sha>` tag to GHCR.
