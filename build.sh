#!/bin/bash
# Compiles Panorama and assembles dist/Panorama.app
set -e; cd "$(dirname "$0")"
swift build -c release
A=dist/Panorama.app; mkdir -p "$A/Contents/MacOS" "$A/Contents/Resources"
cp .build/release/Panorama "$A/Contents/MacOS/Panorama"
rm -rf "$A/Contents/Resources"/*.lproj; cp -R Sources/Panorama/Resources/* "$A/Contents/Resources/"
cat > "$A/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Panorama</string><key>CFBundleDisplayName</key><string>Panorama</string>
<key>CFBundleIdentifier</key><string>app.panorama.galaxy</string><key>CFBundleExecutable</key><string>Panorama</string>
<key>CFBundlePackageType</key><string>APPL</string><key>CFBundleShortVersionString</key><string>1.0.6</string><key>CFBundleVersion</key><string>1</string>
<key>CFBundleIconFile</key><string>AppIcon</string><key>CFBundleDevelopmentRegion</key><string>en</string><key>CFBundleLocalizations</key><array><string>en</string><string>ca</string><string>es</string><string>fr</string><string>de</string><string>ja</string></array><key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/><key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
<key>GCSupportsControllerUserInteraction</key><true/>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
<key>NSAppleEventsUsageDescription</key><string>To list the open tabs of your browsers and close the ones you choose.</string>
<key>NSDesktopFolderUsageDescription</key><string>To measure your files and show them as stars.</string>
<key>NSDocumentsFolderUsageDescription</key><string>To measure your files and show them as stars.</string>
<key>NSDownloadsFolderUsageDescription</key><string>To measure your files and show them as stars.</string>
<key>NSRemovableVolumesUsageDescription</key><string>To measure your files and show them as stars.</string>
<key>NSNetworkVolumesUsageDescription</key><string>To measure your files and show them as stars.</string>
</dict></plist>
P
codesign --force --sign - "$A" 2>/dev/null; echo "$A"
