#!/bin/zsh
# Build MacSnow.app from MacSnow.swift and install it to /Applications
set -e
cd "$(dirname "$0")"
rm -rf build/MacSnow.app
mkdir -p build/MacSnow.app/Contents/MacOS build/MacSnow.app/Contents/Resources
xcrun swiftc -parse-as-library -O -target arm64-apple-macos14.6 \
  -o build/MacSnow.app/Contents/MacOS/MacSnow MacSnow.swift

# App icon: Icon/AppIcon-1024.png -> AppIcon.icns
# (regenerate the PNG with: xcrun swift Icon/make_icon.swift Icon/AppIcon-1024.png)
ICONSET=build/AppIcon.iconset
rm -rf "$ICONSET" && mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s Icon/AppIcon-1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) Icon/AppIcon-1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o build/MacSnow.app/Contents/Resources/AppIcon.icns
cat > build/MacSnow.app/Contents/Info.plist <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleExecutable</key><string>MacSnow</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleIdentifier</key><string>local.MacSnow</string>
<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
<key>CFBundleName</key><string>MacSnow</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.2</string>
<key>CFBundleVersion</key><string>4</string>
<key>LSMinimumSystemVersion</key><string>14.6</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
printf 'APPL????' > build/MacSnow.app/Contents/PkgInfo
# Folders synced by iCloud (e.g. ~/Documents) add Finder/File Provider
# metadata that codesign rejects, so strip it first
xattr -cr build/MacSnow.app
codesign --force --sign - --timestamp=none build/MacSnow.app
if [[ "$1" == "--install" ]]; then
  pkill -x MacSnow || true
  rm -rf /Applications/MacSnow.app
  ditto build/MacSnow.app /Applications/MacSnow.app
  touch /Applications/MacSnow.app   # refresh Finder/Dock icon cache
  echo "Installed to /Applications/MacSnow.app"
fi
