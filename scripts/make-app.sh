#!/bin/bash
# Build "Stretchy Pants.app" into out/. Signed for this Mac only; not notarized.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --jobs 4
bin="$(swift build -c release --show-bin-path)"
app="out/Stretchy Pants.app"
rm -rf "$app" && mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" out/icon.iconset
cp "$bin/StretchyPants" "$app/Contents/MacOS/StretchyPants"
cp "$bin/stretchy" out/stretchy
for size in 16 32 128 256 512; do
  sips -z $size $size brand/icon.png --out "out/icon.iconset/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) brand/icon.png --out "out/icon.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns out/icon.iconset -o "$app/Contents/Resources/AppIcon.icns" && rm -r out/icon.iconset
cat > "$app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.remnantsecurity.stretchypants</string>
<key>CFBundleName</key><string>Stretchy Pants</string>
<key>CFBundleExecutable</key><string>StretchyPants</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
codesign --force --sign - "$app"
echo "built $app"
