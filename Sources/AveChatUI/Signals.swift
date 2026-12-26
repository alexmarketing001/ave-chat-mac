import Foundation

/// 菜单命令要让另一块界面做事时发的通知：发的人不用知道是谁接
extension Notification.Name {
    /// 选图片放进待发区（⌘O）。菜单命令发，输入区接
    static let chatAttach = Notification.Name("ave.chat.attach")
    /// 消息列表翻一屏。object 是 Int：-1 往上（更早）、1 往下。输入区发，消息列表接
    static let chatPage = Notification.Name("ave.chat.page")
}
