<p align="center">
  <img src="docs/images/readme/hero.jpg" alt="Ave 群聊 Mac 版" width="100%">
</p>

<h1 align="center">Ave 群聊 · Mac 版</h1>

<p align="center">
  <b>原生 macOS 群聊客户端。SwiftUI 画界面，AppKit 管滚动，不是网页套壳。</b><br>
  <sub>A native macOS group chat client for Ave, built with SwiftUI + AppKit. Internal beta.</sub>
</p>

<p align="center">
  macOS 14+ &nbsp;·&nbsp; Swift 6 工具链 &nbsp;·&nbsp; 零第三方依赖 &nbsp;·&nbsp; 内部项目，测试中
</p>

---

<p align="center">
  <img src="docs/images/readme/tour.gif" alt="功能一览" width="88%">
</p>

在 Mac 上用自己的 Ave 账号看群、回消息。操作习惯照着 Telegram 来，用过的人不用学。第一次看到这个项目，可以先[打一份演示版](#跑起来)点一遍：不用登录，也不联网。

## 数字

| 22 MB | 0.31 秒 | 10.2 毫秒 | 801 项 |
| :---: | :---: | :---: | :---: |
| 应用本体大小 | 启动到出现窗口 | 5000 条消息的群里，滚动每帧 | 自动测试 |

<sub>同一台 Apple 芯片 Mac 上的内部实测。启动和滚动取中位数，是 2026 年 12 月 25 日量的。</sub>

## 功能

### 从没看的地方接着看

进群停在「以下是新消息」那条线。右下角两个按钮：@ 带着没看过的 @ 条数，点一下去下一条；↓ 带着没看的新消息数。往上翻时，顶上浮着当前看到的是哪一天。没看完就退出，下次打开还从那里接着。

<img src="docs/images/readme/unread.jpg" alt="进群停在新消息分界线，右下角是 @ 和未读条数" width="100%">

### 发个合约，直接看币

价格、涨跌、流动性、持币人、买卖比例，都在消息下面。貔貅、高税、查不清的合约会提醒。推文和网页链接也有预览。

<img src="docs/images/readme/preview.jpg" alt="消息下面的代币卡片" width="100%">

### 写长消息不憋屈

输入框跟着内容长高，最高到聊天区的一半，正在看的消息不跳位。引用、待发图、@ 选人、表情、常用话术都在这一栏。

- 没发出去的草稿记在本机，退出再打开还在
- 打一个冒号接着打字，就联想出表情；表情面板能搜中文和英文
- 图片粘贴、拖进来都行，先进待发区，拖动排好先后再发

<img src="docs/images/readme/composer.jpg" alt="输入框跟着内容长高" width="100%">

### 右键，该有的都有

表情回应、回复、复制、存图、转发、多选、置顶、收藏，全程可以用键盘操作。触控板上两指往左滑一条消息，也是回复它。

<img src="docs/images/readme/menu-dark.jpg" alt="深色模式下的消息右键菜单" width="100%">

### 图片铺满整块屏幕看

点图片、点头像，都从原来的位置放大到整块屏幕，关掉再飞回去。方向键翻页，双指缩放，能旋转、复制、另存；视频也在这里播，能调倍速、开画中画。

### 换会话不用碰鼠标

⌘K 搜索，⌘1–9 换分组，⌥⌘1–9 打开第几个会话，按住 ⌃ 再按 Tab 在最近的会话之间来回换。应用里按 ⌘/ 看全部快捷键。

### 玻璃界面

macOS 26 上，顶栏、输入区、菜单和各种面板用系统的液态玻璃；macOS 14 和 15 自动换成毛玻璃，功能和布局一样。消息气泡、会话列表这些要读字的地方保持实底。

### 更多

<table>
  <tr>
    <td width="50%"><img src="docs/images/readme/pick.jpg" alt="选字复制"><br><b>选字复制</b><br><sub>双击选词，三击选整行，按住拖动选一段</sub></td>
    <td width="50%"><img src="docs/images/readme/folders.jpg" alt="聊天分组"><br><b>聊天分组</b><br><sub>自己建分组、拖动排序，分组栏放左边或上面，⌘1–9 直接切</sub></td>
  </tr>
  <tr>
    <td><img src="docs/images/readme/mention.jpg" alt="@ 选人"><br><b>@ 群成员</b><br><sub>边打边搜，回车确认</sub></td>
    <td><img src="docs/images/readme/search.jpg" alt="搜索"><br><b>⌘K 搜索</b><br><sub>会话、群友、消息一起搜；没打字时列出最近打开的会话</sub></td>
  </tr>
  <tr>
    <td><img src="docs/images/readme/info.jpg" alt="群资料"><br><b>群资料</b><br><sub>整页打开：成员、图片和视频、文件、链接、语音</sub></td>
    <td><img src="docs/images/readme/contacts.jpg" alt="通讯录"><br><b>通讯录</b><br><sub>好友列表；整页资料里有 TA 发过的图片和链接</sub></td>
  </tr>
  <tr>
    <td><img src="docs/images/readme/cards.jpg" alt="聊天区里的卡片"><br><b>各种消息照原样显示</b><br><sub>图片、视频、语音、红包、直播、社群名片、合并转发</sub></td>
    <td><img src="docs/images/readme/appearance.jpg" alt="外观设置"><br><b>外观</b><br><sub>深浅色、主色、聊天背景、字号</sub></td>
  </tr>
</table>

另外还有：一键已读、置顶、定时免打扰、归档（几秒内能撤销）、备注名、收藏、新消息提示音、语音倍速、程序坞未读角标。

### 五种主色，深浅两套

<img src="docs/images/readme/accents.jpg" alt="不同主色和深色模式" width="100%">

## 跑起来

不用装 Xcode，有命令行工具就行。

```bash
xcode-select --install
```

```bash
./scripts/build-app.sh
```

```bash
open "build/dev/Ave 群聊.app"
```

这样打出来的是**演示版**：自带一套编好的群和消息，不用登录、不联网，所有功能都能点一遍，随便发也不会进真实的群。

<details>
<summary><b>更多命令</b></summary>

| 目的 | 命令 |
| --- | --- |
| 打正式版（需要 Ave 内部账号） | `./scripts/build-app.sh release` |
| 跑测试 | `./scripts/test.sh` |
| 摆一个画面并截图（演示数据） | `./scripts/scene.sh 图片.png 'open:新人问答;menu:last'` |

</details>

## 怎么做的

```text
AveChat      入口：窗口、菜单栏
AveChatUI    界面：SwiftUI 画每一行，NSTableView 管滚动和定位
ChatCore     数据：接口、消息解析、轮询、本机状态，不依赖界面，能单独测
```

- **滚动用 AppKit**：SwiftUI 的懒加载列表行高是估的，往上加载历史会跳位。这里每行先量准高度再摆，取到更早的消息时画面留在原处。
- **输入框用 NSTextView**：中文输入法拼到一半时，草稿、搜索和回车都不会乱动。
- **默认只读**：连正式站时，发送和已读同步是两个默认关闭的开关，要使用者自己打开。
- **凭证只在本机**：登录凭证存系统钥匙串，只发给 Ave 自己的服务器，不跟随跳转。
- **预览不带身份**：链接预览用单独的无 Cookie 连接去取，拒绝内网地址，能在设置里关掉。正式版的代币卡片要自备 Ave Data API 的 key，放在本机文件里。
- **动画交给系统**：整页滑入、消息升起、别的行让位都是图层动画，不改布局，尊重「减弱动态效果」。
- **玻璃只有一个出口**：所有玻璃都从一个文件出，浮着的东西才用，老系统在那里统一退回毛玻璃。
- **看过才算看过**：窗口在后台、上面盖着别的页时来的消息不算看过；看到哪一条只记在本机，只有群和序号。
- **草稿只留在本机**：每个账号各记各的，退出登录时一起删掉。
- **不常驻**：没有登录项、后台程序和系统通知。

## 现在到哪了

| 状态 | 内容 |
| --- | --- |
| 能用 | 看群、看消息、未读和 @ 提示、选字复制、代币卡片、推文和网页预览、搜索、发文字和图片、引用、@、转发（图片照原样发）、撤回、群成员、草稿、看图和存图、语音和视频播放、提示音 |
| 只存在本机 | 置顶、免打扰、归档、分组、表情回应、收藏、备注、常用话术 |
| 只是演示 | 私聊、语音输入、收发文件、发红包、群管理、英文界面 |

连正式站时默认只能看，发送要自己在设置里打开；发送类功能还没有在真实群里完整验证。新消息靠轮询，几秒内到。搜索只找得到这台电脑已经取到的消息。

---

<p align="center"><sub>本页截图全部是内置的示例数据，人名、群名和消息都是编的。</sub></p>
