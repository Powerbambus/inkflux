#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Makes the PNG icons of the Linux package from app/assets/icon/icon-rounded.svg.
# They are loaded by app/linux/runner/my_application.cc and installed by
# app/linux/CMakeLists.txt. Needs rsvg-convert (Fedora: librsvg2-tools, Debian
# and Ubuntu: librsvg2-bin). Run it from anywhere; it finds the repository.
set -euo pipefail
cd "$(dirname "$0")/.."
src=app/assets/icon/icon-rounded.svg
out=app/linux/packaging/icons
command -v rsvg-convert >/dev/null || { echo "rsvg-convert is missing" >&2; exit 1; }
for size in 16 24 32 48 64 128 256 512; do
  rsvg-convert -w "$size" -h "$size" "$src" -o "$out/$size.png"
done
cp "$src" "$out/dev.heinestudios.inkflux.svg"
echo "Icons written to $out"
