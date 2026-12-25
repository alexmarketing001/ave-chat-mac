#!/bin/sh
# 跑测试（和调试版共用 .build/dev）。只装了命令行工具、没装 Xcode 时，Testing 框架要自己指路径。JOBS=3 可以限制同时编译的任务数
cd "$(dirname "$0")/.." || exit 1
D=$(xcode-select -p)/Library/Developer
[ -n "$JOBS" ] && set -- -j "$JOBS" "$@"
[ -d "$D/Frameworks/Testing.framework" ] && set -- -Xswiftc "-F$D/Frameworks" -Xlinker "-F$D/Frameworks" -Xlinker -rpath -Xlinker "$D/Frameworks" -Xlinker -rpath -Xlinker "$D/usr/lib" "$@"
exec swift test --scratch-path .build/dev "$@"
