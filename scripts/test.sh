#!/bin/sh
# 跑测试（和调试版共用 .build/dev）。只装了命令行工具、没装 Xcode 时，Testing 框架要自己指路径。JOBS=3 可以限制同时编译的任务数
cd "$(dirname "$0")/.." || exit 1
ALL=$#
D=$(xcode-select -p)/Library/Developer
[ -n "$JOBS" ] && set -- -j "$JOBS" "$@"
[ -d "$D/Frameworks/Testing.framework" ] && set -- -Xswiftc "-F$D/Frameworks" -Xlinker "-F$D/Frameworks" -Xlinker -rpath -Xlinker "$D/Frameworks" -Xlinker -rpath -Xlinker "$D/usr/lib" "$@"
[ "$ALL" -gt 0 ] && exec swift test --scratch-path .build/dev "$@"
# 跑全部时分两趟：查鼠标光标的那条单独跑。光标全系统只有一个，和几百条界面测试挤在一起时会被别的测试换掉
ALONE=能选的字上才是I形光标
swift test --scratch-path .build/dev "$@" --skip "$ALONE"; A=$?
swift test --scratch-path .build/dev "$@" --skip-build --filter "$ALONE"; B=$?
[ $A -eq 0 ] && [ $B -eq 0 ]
