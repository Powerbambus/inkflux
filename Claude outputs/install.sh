#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Installs InkFlux for the current user from the unpacked release archive:
# the program, the menu entry, the icons and the AppStream metadata. It needs
# no root rights and writes only below $PREFIX (default: ~/.local).
#
#   ./install.sh              install or update
#   ./install.sh --uninstall  remove everything this script installed
#
# Set PREFIX to install somewhere else, for example PREFIX=/usr/local with sudo.
set -euo pipefail

app_id=dev.heinestudios.inkflux
prefix=${PREFIX:-$HOME/.local}
src=$(cd "$(dirname "$0")" && pwd)

app_dir=$prefix/share/inkflux
bin_link=$prefix/bin/inkflux
desktop_file=$prefix/share/applications/$app_id.desktop
metainfo_file=$prefix/share/metainfo/$app_id.metainfo.xml
icon_root=$prefix/share/icons/hicolor
icon_sizes="16 24 32 48 64 128 256 512"

refresh_caches() {
  command -v update-desktop-database >/dev/null &&
    update-desktop-database "$prefix/share/applications" 2>/dev/null || true
  command -v gtk-update-icon-cache >/dev/null &&
    gtk-update-icon-cache -q -t "$icon_root" 2>/dev/null || true
}

uninstall() {
  rm -rf "$app_dir"
  rm -f "$bin_link" "$desktop_file" "$metainfo_file"
  rm -f "$icon_root/scalable/apps/$app_id.svg"
  for size in $icon_sizes; do
    rm -f "$icon_root/${size}x${size}/apps/$app_id.png"
  done
  refresh_caches
  echo "InkFlux removed from $prefix. Your notes were not touched."
}

if [ "${1:-}" = "--uninstall" ]; then
  uninstall
  exit 0
fi
if [ $# -gt 0 ]; then
  echo "Usage: $0 [--uninstall]" >&2
  exit 2
fi

# Refuse to run from the wrong place, so a broken archive fails early.
for f in inkflux packaging/$app_id.desktop packaging/$app_id.metainfo.xml \
         packaging/icons/$app_id.svg; do
  [ -e "$src/$f" ] || { echo "Missing $f next to install.sh" >&2; exit 1; }
done

# Replace an older installation completely, so removed files do not linger.
rm -rf "$app_dir"
mkdir -p "$app_dir" "$prefix/bin" "$(dirname "$desktop_file")" \
         "$(dirname "$metainfo_file")" "$icon_root/scalable/apps"
cp -r "$src/inkflux" "$src/lib" "$src/data" "$app_dir/"
for f in LICENSE THIRD_PARTY_LICENSES.md PDFIUM_LICENSES.txt README.md; do
  [ -e "$src/$f" ] && cp "$src/$f" "$app_dir/"
done
chmod 755 "$app_dir/inkflux"
ln -sf "$app_dir/inkflux" "$bin_link"

# The shipped entry says Exec=inkflux, which only works if ~/.local/bin is on
# the PATH of the desktop session. Use the absolute path instead.
sed "s|^Exec=.*|Exec=$app_dir/inkflux|" \
  "$src/packaging/$app_id.desktop" > "$desktop_file"
cp "$src/packaging/$app_id.metainfo.xml" "$metainfo_file"

cp "$src/packaging/icons/$app_id.svg" "$icon_root/scalable/apps/"
for size in $icon_sizes; do
  mkdir -p "$icon_root/${size}x${size}/apps"
  cp "$src/packaging/icons/$size.png" "$icon_root/${size}x${size}/apps/$app_id.png"
done

refresh_caches
echo "InkFlux installed to $app_dir."
case ":$PATH:" in
  *":$prefix/bin:"*) ;;
  *) echo "Note: $prefix/bin is not on your PATH. Start InkFlux from the menu." ;;
esac
