#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
: "${KIKOTO_URL:?Set KIKOTO_URL to the NAS web address}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
dest="$HOME/Applications/Kikoto.app"
app="$work/Kikoto.app"
mkdir -p "$app/Contents/"{Resources,MacOS} "$work/Kikoto.iconset" "$HOME/Applications"
host="${KIKOTO_URL#*://}"
host="${host%%[:/]*}"
[[ "$host" =~ ^[A-Za-z0-9.-]+$ ]]
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Kikoto</string>
<key>CFBundleName</key><string>Kikoto</string>
<key>CFBundleIdentifier</key><string>local.sara.KikotoPlayer</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleIconFile</key><string>Kikoto</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSLocalNetworkUsageDescription</key><string>NAS上のKikotoに接続して音声や動画を再生します。</string>
<key>NSAppTransportSecurity</key><dict><key>NSExceptionDomains</key><dict><key>$host</key><dict><key>NSExceptionAllowsInsecureHTTPLoads</key><true/></dict></dict></dict>
</dict></plist>
PLIST
plutil -insert KikotoURL -string "$KIKOTO_URL" "$app/Contents/Info.plist"
for n in 16 32 128 256 512; do
  for scale in 1 2; do
    suffix=""
    if [[ "$scale" = 2 ]]; then suffix="@2x"; fi
    sips -Z "$((n*scale))" ../frontend/public/kikoto-sara-icon-512.png --out "$work/Kikoto.iconset/icon_${n}x${n}$suffix.png" >/dev/null
  done
done
iconutil -c icns "$work/Kikoto.iconset" -o "$app/Contents/Resources/Kikoto.icns"
swiftc -O Kikoto.swift -o "$app/Contents/MacOS/Kikoto"
codesign --force --sign - "$app"
if [[ -e "$dest" ]]; then
  [[ "$(plutil -extract CFBundleIdentifier raw "$dest/Contents/Info.plist")" = local.sara.KikotoPlayer ]]
  mv "$dest" "$work/old.app"
fi
mv "$app" "$dest" || { mv "$work/old.app" "$dest"; exit 1; }
codesign --verify --strict "$dest"
