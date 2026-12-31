#!/bin/sh
# 打成 .app（临时签名：没有苹果开发者证书，拿到别的电脑上第一次打开要手动放行）。
#   ./scripts/build-app.sh            调试版 → build/dev/Ave 群聊.app（默认用演示数据，不碰正式站；和测试共用 .build/dev）
#   ./scripts/build-app.sh release    正式版 → build/Ave 群聊.app（默认连正式站）
# JOBS=3 可以限制同时编译的任务数。ARCHS='arm64 x86_64' 打通用版（Apple 芯片和 Intel 都能用），不写就是这台电脑的芯片
# 要发给别人的安装包用 ./scripts/make-dmg.sh
set -e
cd "$(dirname "$0")/.."
C="${1:-debug}"
if [ "$C" = release ]; then OUT="${OUT_DIR:-build}"; set -- -c release; else OUT=build/dev; set -- --scratch-path .build/dev; fi
[ -n "$JOBS" ] && set -- "$@" -j "$JOBS"
if [ -n "$ARCHS" ]; then
  # 每种芯片各编一份，后面再拼到一起
  for A in $ARCHS; do
    T="$A-apple-macosx14.0"; S="${SCRATCH:-.build}/$A"
    swift build "$@" --scratch-path "$S" --triple "$T" --product AveChat
    BIN=$(swift build "$@" --scratch-path "$S" --triple "$T" --show-bin-path); BINS="$BINS $BIN/AveChat"
  done
else
  swift build "$@" --product AveChat
  BIN=$(swift build "$@" --show-bin-path); BINS=
fi
APP="$OUT/Ave 群聊.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
if [ -n "$BINS" ]; then lipo -create $BINS -output "$APP/Contents/MacOS/AveChat"; else cp "$BIN/AveChat" "$APP/Contents/MacOS/AveChat"; fi
# 正式版去掉调试信息：里面记着每个源文件在自己电脑上的文件夹（带用户名），不发给别人
if [ "$C" = release ]; then strip -S "$APP/Contents/MacOS/AveChat" 2>/dev/null; ! strings - "$APP/Contents/MacOS/AveChat" | grep -q '/U[s]ers/' || { echo "程序里还带着自己电脑的文件夹"; exit 1; }; fi
cp packaging/AppIcon.icns "$APP/Contents/Resources/"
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
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleShortVersionString</key><string>0.4.1</string>
<key>CFBundleVersion</key><string>7</string>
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
