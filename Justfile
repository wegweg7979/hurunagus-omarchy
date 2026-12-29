# Hurunagus Omarchy (Arch Linux bootc + Omarchy)

image_name := "hurunagus-omarchy"
local_image := "localhost/hurunagus-omarchy:latest"

default: build

# Print the image name the GHCR publish workflow pushes.
[group('Utility')]
image_name:
    @echo {{ image_name }}

# Check Justfile formatting (run by CI before any build).
[group('Utility')]
check:
    just --unstable --fmt --check -f Justfile

# Build the image on top of the published Arch Omarchy base.
[group('build')]
build:
    podman build -t {{ local_image }} .

# Run bootc's static image lints.
[group('check')]
lint:
    podman run --rm {{ local_image }} bootc container lint --no-truncate

# Remove generated test artifacts.
[group('clean')]
clean:
    rm -rf test/tmp
