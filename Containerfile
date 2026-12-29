# syntax=docker/dockerfile:1
#
# hurunagus-omarchy - Hurunagus theming and software choices on the Arch Linux
# bootc Omarchy image.
#
# Build:
#   podman build -t localhost/hurunagus-omarchy:latest .
#
# The base (ghcr.io/wegweg7979/arch-bootc-omarchy, built weekly from
# ~/Work/arch-bootc) already carries the whole immutable adaptation: bootc
# v1.17.5 built from source on a composefs-native root, systemd-boot, the
# bootupd GRUB payload for the Anaconda installer, the Omarchy 4.6.3 payload
# (183 packages), omarchy-distro=arch-ostree, the dispatchers and gated
# migrations, and the bootc-based omarchy-update. This repo only adds the
# Hurunagus delta on top.
#
# The base moves on its own weekly schedule (Mondays 04:23 UTC); this repo's
# CI runs Tuesdays 06:00 UTC so it picks up the week's base without pinning a
# digest that would freeze it.

ARG BASE=ghcr.io/wegweg7979/arch-bootc-omarchy:latest
FROM ${BASE}

SHELL ["/bin/bash", "-c"]

# Build context, removed after the build script runs so the payload is not
# carried in the final image (the copied files live in this layer; the rm
# whiteout keeps only what build.sh installs).
COPY build_files /tmp/hurunagus-build/build_files
COPY system_files /tmp/hurunagus-build/system_files
COPY system-flatpaks.list /tmp/hurunagus-build/system-flatpaks.list

RUN bash /tmp/hurunagus-build/build_files/build.sh all && \
    rm -rf /tmp/hurunagus-build

# Verify final image and contents are correct.
RUN bootc container lint --no-truncate

# OCI metadata: the source label is what links the GHCR package to this repo on
# the first workflow push (the base image's source label names arch-bootc).
LABEL org.opencontainers.image.source="https://github.com/wegweg7979/hurunagus-omarchy" \
      org.opencontainers.image.title="hurunagus-omarchy" \
      org.opencontainers.image.description="Arch Linux bootc + Omarchy 4 with Hurunagus theming and software"
