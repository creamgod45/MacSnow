#!/bin/zsh
# Build MacSnow.app from MacSnow.swift and install it to /Applications
set -e
cd "$(dirname "$0")"
rm -rf build/MacSnow.app
mkdir -p build/MacSnow.app/Contents/MacOS build/MacSnow.app/Contents/Resources
xcrun swiftc -parse-as-library -O -target arm64-apple-macos14.6 \
  -o build/MacSnow.app/Contents/MacOS/MacSnow MacSnow.swift
cat > build/MacSnow.app/Contents/Info.plist <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleExecutable</key><string>MacSnow</string>
<key>CFBundleIdentifier</key><string>local.MacSnow</string>
<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
<key>CFBundleName</key><string>MacSnow</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.1.1</string>
<key>CFBundleVersion</key><string>3</string>
<key>LSMinimumSystemVersion</key><string>14.6</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
printf 'APPL????' > build/MacSnow.app/Contents/PkgInfo
codesign --force --sign - --timestamp=none build/MacSnow.app
if [[ "$1" == "--install" ]]; then
  pkill -x MacSnow || true
  rm -rf /Applications/MacSnow.app
  ditto build/MacSnow.app /Applications/MacSnow.app
  echo "Installed to /Applications/MacSnow.app"
fi
