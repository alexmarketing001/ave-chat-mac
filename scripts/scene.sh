#!/bin/sh
# 用演示数据摆一个画面并截图（不联网、不碰用户的设置）：
#   ./scripts/scene.sh 图片路径 '命令:参数;命令:参数;…'
# 例：./scripts/scene.sh /tmp/a.png 'open:新人问答;menu:last'      LOOK=dark 深色   SIZE=1180x780 窗口大小
# 命令见 Sources/AveChatUI/Probe.swift。先跑 ./scripts/build-app.sh 打调试版
# 滚列表：wheel:x,y,dy（这个点下面的滚动区，正数往上；会话列表、通讯录、设置页、面板都行），消息列表另有 scroll:数字
# 到登录页：logout:（直接退）。command:logout 和真的一样先弹确认框，要再点「退出登录」
# 图是在进程里离屏画的：毛玻璃、阴影的细处和屏幕上略有出入，拿不准的在真窗口里再看
cd "$(dirname "$0")/.." || exit 1
OUT=$1; DO=$2
env AVE_CHAT_DO="size:${SIZE:-1180x780};look:${LOOK:-light};$DO;shot:$OUT" AVE_CHAT_LIVE="${LIVE:-0}" "build/dev/Ave 群聊.app/Contents/MacOS/AveChat" -ApplePersistenceIgnoreState YES 2>&1 | grep -v "ApplePersistenceIgnoreState"
exit 0
