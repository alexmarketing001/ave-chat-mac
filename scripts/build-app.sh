#!/bin/sh
# 打成 .app（临时签名，只能在本机用）。
#   ./scripts/build-app.sh            调试版 → build/dev/Ave 群聊.app（默认用演示数据，不碰正式站；和测试共用 .build/dev）
#   ./scripts/build-app.sh release    正式版 → build/Ave 群聊.app（默认连正式站、只读）
# JOBS=3 可以限制同时编译的任务数
set -e
cd "$(dirname "$0")/.."
C="${1:-debug}"
if [ "$C" = release ]; then OUT="${OUT_DIR:-build}"; set -- -c release; else OUT=build/dev; set -- --scratch-path .build/dev; fi
[ -n "$JOBS" ] && set -- "$@" -j "$JOBS"
swift build "$@" --product AveChat
BIN=$(swift build "$@" --show-bin-path)
APP="$OUT/Ave 群聊.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/AveChat" "$APP/Contents/MacOS/AveChat"
rm -rf "$APP/Contents/Resources/AveChatMac_AveChatUI.bundle"
cp -R "$BIN/AveChatMac_AveChatUI.bundle" "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>ai.ave.chat.prototype</string>
<key>CFBundleName</key><string>Ave 群聊</string>
<key>CFBundleDisplayName</key><string>Ave 群聊</string>
<key>CFBundleExecutable</key><string>AveChat</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.2.0</string>
<key>CFBundleVersion</key><string>2</string>
<key>CFBundleDevelopmentRegion</key><string>zh_CN</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSMicrophoneUsageDescription</key><string>点了输入框旁边的话筒以后，把你说的话写成字。只在你点了以后才听。</string>
<key>NSSpeechRecognitionUsageDescription</key><string>把你说的话写成字放进输入框。只用这台电脑上的识别，声音不发到网上。</string>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict></plist>
P
codesign --force --deep --sign - "$APP"
echo "$APP"
