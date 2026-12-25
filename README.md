<p align="center">
  <img src="docs/images/readme/hero.jpg" alt="Ave 群聊 Mac 版" width="100%">
</p>

<h1 align="center">Ave 群聊 · Mac 版</h1>

<p align="center">
  <b>原生 macOS 群聊客户端。SwiftUI 画界面，AppKit 管滚动，不是网页套壳。</b><br>
  <sub>A native macOS group chat client for Ave, built with SwiftUI + AppKit. Internal beta.</sub>
</p>

<p align="center">
  macOS 14+ &nbsp;·&nbsp; Swift 6 工具链 &nbsp;·&nbsp; 零第三方依赖 &nbsp;·&nbsp; 内部测试中
</p>

---

<p align="center">
  <img src="docs/images/readme/tour.gif" alt="功能一览" width="88%">
</p>

## 数字

| 13 MB | 0.33 秒 | 9.5 毫秒 | 424 项 |
| :---: | :---: | :---: | :---: |
| 应用本体大小 | 启动到出现窗口 | 5000 条消息的群里，滚动每帧 | 自动测试 |

<sub>同一台 Apple 芯片 Mac 上的内部实测，启动和滚动取中位数。</sub>

## 功能

### 右键，该有的都有

表情回应、回复、复制、转发、多选、置顶、收藏，全程可以用键盘操作。

<img src="docs/images/readme/menu-dark.jpg" alt="深色模式下的消息右键菜单" width="100%">

### 消息照原样显示

图片、视频、语音、引用、@、链接、合约地址、红包和代币卡片、合并转发。往上翻不跳位。

<img src="docs/images/readme/cards.jpg" alt="聊天区里的图片和卡片" width="100%">

### 发个合约，直接看币

价格、涨跌、流动性、持币人、买卖比例，都在消息下面。貔貅、高税、查不清的合约会提醒。推文和网页链接也有预览。

<img src="docs/images/readme/preview.jpg" alt="消息下面的代币卡片" width="100%">

### 找人、找消息、找文件

<table>
  <tr>
    <td width="50%"><img src="docs/images/readme/mention.jpg" alt="@ 选人"><br><b>@ 群成员</b><br><sub>边打边搜，回车确认</sub></td>
    <td width="50%"><img src="docs/images/readme/search.jpg" alt="搜索"><br><b>⌘K 搜索</b><br><sub>会话、群友、消息一起搜</sub></td>
  </tr>
  <tr>
    <td><img src="docs/images/readme/info.jpg" alt="群资料"><br><b>群资料</b><br><sub>成员、图片和视频、文件、链接</sub></td>
    <td><img src="docs/images/readme/contacts.jpg" alt="通讯录"><br><b>通讯录</b><br><sub>好友列表；点头像看整页资料</sub></td>
  </tr>
</table>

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

这样打出来的是**演示版**：自带 18 个会话的示例数据，不用登录、不联网，所有功能都能点一遍。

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
- **动画交给系统**：资料页滑入、消息升起都是图层动画，不改布局，尊重「减弱动态效果」。
- **不常驻**：没有登录项、后台程序和系统通知。

## 现在到哪了

| 状态 | 内容 |
| --- | --- |
| 能用 | 看群、看消息、代币卡片、推文和网页预览、搜索、发文字和图片、引用、@、转发、撤回、群成员、看图、语音和视频播放 |
| 只存在本机 | 置顶、免打扰、归档、分组、表情回应、收藏、备注、常用话术 |
| 只是演示 | 私聊、语音输入、发文件和红包、群管理 |

发送类功能还没有在真实群里完整验证。新消息靠轮询，几秒内到。

---

<p align="center"><sub>本页截图全部是内置的示例数据，人名、群名和消息都是编的。</sub></p>
