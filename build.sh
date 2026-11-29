#!/bin/zsh
set -euo pipefail
root=${0:A:h}
out="${1:-$root/NotchDesk.app}"
mkdir -p "$out/Contents/MacOS" "$out/Contents/Resources"
mkdir -p "$root/.build/module-cache"
export CLANG_MODULE_CACHE_PATH="$root/.build/module-cache"
export SWIFT_MODULECACHE_PATH="$root/.build/module-cache"
cp "$root/Info.plist" "$out/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add :NotchDeskHookEventsPath string $root/.build/hook-probe/events.jsonl" "$out/Contents/Info.plist"
cp "$root/Assets/NotchDesk.icns" "$out/Contents/Resources/NotchDesk.icns"
vendor="$root/Vendor/mediaremote-adapter"
framework="$out/Contents/Frameworks/MediaRemoteAdapter.framework"
binary="$framework/Versions/A/MediaRemoteAdapter"
mkdir -p "$framework/Versions/A/Resources" "$out/Contents/Resources"
ln -sfn A "$framework/Versions/Current"
ln -sfn Versions/Current/MediaRemoteAdapter "$framework/MediaRemoteAdapter"
ln -sfn Versions/Current/Resources "$framework/Resources"
cat > "$framework/Resources/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.vandenbe.MediaRemoteAdapter</string>
<key>CFBundleName</key><string>MediaRemoteAdapter</string>
<key>CFBundleExecutable</key><string>MediaRemoteAdapter</string>
<key>CFBundlePackageType</key><string>FMWK</string>
<key>CFBundleVersion</key><string>1</string>
</dict></plist>
PLIST
clang -dynamiclib -fobjc-arc -O2 -framework Foundation -framework AppKit -framework UniformTypeIdentifiers \
  -I "$vendor/include" -I "$vendor/src" \
  "$vendor"/src/adapter/*.m "$vendor"/src/private/*.m "$vendor"/src/utility/*.m \
  -o "$binary"
cp "$vendor/bin/mediaremote-adapter.pl" "$out/Contents/Resources/"
cp "$vendor/LICENSE" "$out/Contents/Resources/MediaRemoteAdapter-LICENSE"
codesign --force --sign - "$framework"
swiftc -O -parse-as-library -framework AppKit -framework SwiftUI -framework EventKit -framework AVFoundation -lsqlite3 \
  "$root/NotchDesk.swift" "$root/NowPlaying.swift" "$root/LayoutSettings.swift" "$root/PanelAnimation.swift" "$root/CodexApproval.swift" "$root/Agenda.swift" "$root/Utilities.swift" -o "$out/Contents/MacOS/NotchDesk"
codesign --force --sign - "$out"
echo "$out"
