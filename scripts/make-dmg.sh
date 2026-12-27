#!/bin/sh
# 打发给别人的安装包：打开就是「把图标拖到右边的文件夹」。
#   ./scripts/make-dmg.sh      → build/dmg/Ave-Chat-Apple-Silicon.dmg（M 芯片）、build/dmg/Ave-Chat-Universal.dmg（M 芯片和 Intel 都能用）
# 编译放在 /private/tmp：程序里会记下编译时的文件夹，不把自己电脑的用户名带出去。JOBS=3 限制同时编译的任务数
set -e
cd "$(dirname "$0")/.."
export SCRATCH="${SCRATCH:-/private/tmp/ave-chat-release}"
NAME="Ave 群聊"; OUT=build/dmg; mkdir -p "$OUT"
[ -e "/Volumes/$NAME" ] && { echo "已经有一个叫「$NAME」的磁盘开着，先推出再跑"; exit 1; }
TMP=$(mktemp -d)
swift packaging/dmg-art.swift "$TMP/bg.tiff"
pack() {
  ARCHS="$1" OUT_DIR="build/$2" ./scripts/build-app.sh release
  APP="build/$2/$NAME.app"
  if strings - "$APP/Contents/MacOS/AveChat" | grep -q "/U[s]ers/"; then echo "程序里带着这台电脑的文件夹名，先查一下"; exit 1; fi
  R="$TMP/$2"; mkdir -p "$R/.background"; cp -R "$APP" "$R/"; ln -s /Applications "$R/Applications"; cp "$TMP/bg.tiff" "$R/.background/"
  hdiutil create -quiet -volname "$NAME" -srcfolder "$R" -fs HFS+ -format UDRW -size "$(( $(du -sm "$R" | cut -f1) + 20 ))m" "$TMP/$2.dmg"
  # -nobrowse：不出现在访达里，也不弹窗口
  hdiutil attach -quiet -nobrowse -noautoopen "$TMP/$2.dmg"
  swift -suppress-warnings packaging/dmg-layout.swift "/Volumes/$NAME" "$NAME.app"
  rm -rf "/Volumes/$NAME/.fseventsd" "/Volumes/$NAME/.Trashes"
  sync; hdiutil detach -quiet "/Volumes/$NAME" || { sleep 3; hdiutil detach -quiet "/Volumes/$NAME"; }
  hdiutil convert -quiet -ov "$TMP/$2.dmg" -format ULFO -o "$OUT/$3.dmg"
  # 从成品里读回来核对一遍
  hdiutil attach -quiet -nobrowse -noautoopen -readonly "$OUT/$3.dmg"
  swift -suppress-warnings packaging/dmg-layout.swift --check "/Volumes/$NAME"; codesign --verify --deep --strict "/Volumes/$NAME/$NAME.app" && echo "签名完好"; lipo -archs "/Volumes/$NAME/$NAME.app/Contents/MacOS/AveChat"
  hdiutil detach -quiet "/Volumes/$NAME" || { sleep 3; hdiutil detach -quiet "/Volumes/$NAME"; }
}
pack arm64 arm Ave-Chat-Apple-Silicon
pack "arm64 x86_64" universal Ave-Chat-Universal
rm -rf "$TMP"
(cd "$OUT" && shasum -a 256 *.dmg | tee SHA256.txt); ls -la "$OUT"
