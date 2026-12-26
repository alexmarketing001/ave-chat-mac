#!/bin/sh
# 跑测试（和调试版共用 .build/dev）。只装了命令行工具、没装 Xcode 时，Testing 框架要自己指路径。JOBS=3 可以限制同时编译的任务数
cd "$(dirname "$0")/.." || exit 1
ALL=$#
D=$(xcode-select -p)/Library/Developer
[ -n "$JOBS" ] && set -- -j "$JOBS" "$@"
[ -d "$D/Frameworks/Testing.framework" ] && set -- -Xswiftc "-F$D/Frameworks" -Xlinker "-F$D/Frameworks" -Xlinker -rpath -Xlinker "$D/Frameworks" -Xlinker -rpath -Xlinker "$D/usr/lib" "$@"
[ "$ALL" -gt 0 ] && exec swift test --scratch-path .build/dev "$@"
# 跑全部时分三趟：查鼠标光标的那条单独跑。光标全系统只有一个，和几百条界面测试挤在一起时会被别的测试换掉
ALONE=能选的字上才是I形光标
# 一条一条挨个跑：界面测试都挤在同一个主线程上，还共用一份演示数据和几个全局开关，一千条同时开跑时等着的醒得太晚、互相改数据，
# 每次都有一两条误报。挨个跑多花一分半，结果是准的
set -- --no-parallel "$@"
swift test --scratch-path .build/dev "$@" --skip "$ALONE"; A=$?
swift test --scratch-path .build/dev "$@" --skip-build --filter "$ALONE"; B=$?
# 会话列表滚动位置在老系统（毛玻璃）上再走一遍。玻璃开关是全局的，在同一个进程里临时改会牵连别的界面测试，所以另起一趟
AVE_CHAT_GLASS=0 swift test --scratch-path .build/dev "$@" --skip-build --filter 会话列表回到原处; C=$?
[ $A -eq 0 ] && [ $B -eq 0 ] && [ $C -eq 0 ]
