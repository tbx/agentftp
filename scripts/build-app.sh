#!/bin/bash
# Builds dist/<name>.app. Works without Xcode and without an Apple account.
set -euo pipefail
cd "$(dirname "$0")/.."
name=$(sed -n 's/.*static let name = "\(.*\)"/\1/p' Sources/FTPCore/Brand.swift)
id=$(sed -n 's/.*static let id = "\(.*\)"/\1/p' Sources/FTPCore/Brand.swift)
version=$(sed -n 's/.*static let version = "\(.*\)"/\1/p' Sources/FTPCore/Brand.swift)

swift build -c release --product FTPApp 2>&1 | grep -E "error:|Build|Compiling" || true
binary="$(swift build -c release --show-bin-path)/FTPApp"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
app="$work/$name.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/$id"
cp Resources/* "$app/Contents/Resources/"
swift scripts/icon.swift "$work/icon.iconset"
iconutil -c icns "$work/icon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>$name</string>
<key>CFBundleDisplayName</key><string>$name</string>
<key>CFBundleExecutable</key><string>$id</string>
<key>CFBundleIdentifier</key><string>com.leingruberconsulting.$id</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$(date +%Y%m%d%H%M)</string>
<key>CFBundleDevelopmentRegion</key><string>de</string>
<key>CFBundleLocalizations</key><array><string>de</string></array>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSLocalNetworkUsageDescription</key><string>Für Server in deinem eigenen Netzwerk.</string>
</dict></plist>
PLIST
codesign --force --options runtime --sign - "$app"
codesign --verify --strict "$app"

mkdir -p dist
if [ -e "dist/$name.app" ]; then
    mkdir -p dist/_old
    mv "dist/$name.app" "dist/_old/$name $(date +%Y-%m-%d_%H%M%S).app"
fi
cp -R "$app" dist/
echo "Fertig: dist/$name.app"
