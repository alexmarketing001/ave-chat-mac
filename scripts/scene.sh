#!/bin/sh
# 用演示数据摆一个画面并截图（不联网、不碰用户的设置）：
#   ./scripts/scene.sh 图片路径 '命令:参数;命令:参数;…'
# 例：./scripts/scene.sh /tmp/a.png 'open:新人问答;menu:last'      LOOK=dark 深色   SIZE=1180x780 窗口大小
# 命令见 Sources/AveChatUI/Probe.swift。先跑 ./scripts/build-app.sh 打调试版
# 滚列表：wheel:x,y,dy（这个点下面的滚动区，正数往上；会话列表、通讯录、设置页、面板都行），消息列表另有 scroll:数字
# 到登录页：logout:（直接退）。command:logout 和真的一样先弹确认框，要再点「退出登录」
# WIN=1 拍屏幕上真正合成出来的窗口（看玻璃用这个；要 macOS 14.4）；不加是进程里离屏画的
# 检查全程在后台：窗口压在最底下、挪到屏幕边上，不抢前台、不进程序坞，不影响用电脑的人（见 ProbeWindow.swift 的 Backstage）
# 图是在进程里离屏画的：毛玻璃、阴影的细处和屏幕上略有出入，拿不准的在真窗口里再看
cd "$(dirname "$0")/.." || exit 1
OUT=$1; DO=$2
# 拍真窗口要排队：几个窗口叠在一起，被挡住的那个系统不再给玻璃取底色，拍到的是旧颜色
if [ "$WIN" = 1 ]; then
  LOCK="${TMPDIR:-/tmp}/ave-chat-winshot.lock"
  for _ in $(seq 1 600); do mkdir "$LOCK" 2>/dev/null && break; [ -n "$(find "$LOCK" -maxdepth 0 -mmin +3 2>/dev/null)" ] && rmdir "$LOCK" 2>/dev/null; sleep 0.5; done
  trap 'rmdir "$LOCK" 2>/dev/null' EXIT
fi
env AVE_CHAT_DO="size:${SIZE:-1180x780};$DO;$([ "$WIN" = 1 ] && echo winshot || echo shot):$OUT" AVE_CHAT_LOOK="${LOOK:-light}" AVE_CHAT_LIVE="${LIVE:-0}" "${APP:-build/dev/Ave 群聊.app}/Contents/MacOS/AveChat" -ApplePersistenceIgnoreState YES 2>&1 | grep -v "ApplePersistenceIgnoreState"
exit 0
