#!/usr/bin/env bash
# Packages a GitHub Ubuntu runner needs to build the game natively (SDL's video and audio backends,
# WebKitGTK for the Linux GOG sign-in), for .github/workflows/antares.yml.
set -euo pipefail
sudo apt-get update
sudo apt-get install --no-install-recommends -y \
    build-essential cmake ninja-build pkg-config python3 unzip \
    libasound2-dev libpulse-dev libaudio-dev libjack-dev libsndio-dev \
    libx11-dev libxext-dev libxrandr-dev libxcursor-dev libxfixes-dev \
    libxi-dev libxss-dev libxtst-dev libxkbcommon-dev \
    libwayland-dev libdecor-0-dev libdrm-dev libgbm-dev \
    libgl1-mesa-dev libegl1-mesa-dev libgles2-mesa-dev \
    libudev-dev libdbus-1-dev libibus-1.0-dev libpipewire-0.3-dev \
    libwebkit2gtk-4.1-dev libgtk-3-dev
