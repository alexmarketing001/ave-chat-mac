import SwiftUI

/// 各页共用的几档动画。浮层出现收起用 Motion.pop、选中块流动用 Motion.flow（在 Glass.swift），整页滑动见 SlideSpring；其余的从这里挑，不各写各的数。
/// 系统开了「减弱动态效果」时四档都变成 0.12 秒的淡入淡出，位移和缩放要用下面的 shift、scale、appear 去掉：只换时长的话东西还是会飞
extension Motion {
    /// 各档多久（秒）。直接给图层加动画时用
    enum Time { static let row = 0.2, jump = 0.35, small = 0.3, press = 0.267, fade = 0.12 }
    private static func pick(_ a: Animation) -> Animation { reduced ? .easeOut(duration: Time.fade) : a }
    /// 行让位、变高、插入删除，输入区变高
    static var row: Animation { pick(.easeOut(duration: Time.row)) }
    /// 列表滚到某一条、滚到头。开了「减弱动态效果」时不要滚，直接到位
    static var jump: Animation { pick(.spring(duration: Time.jump, bounce: 0)) }
    /// 小东西出现、消失、换大小：勾选圈、角标、框里的小按钮
    static var small: Animation { pick(.spring(duration: Time.small, bounce: 0)) }
    /// 按下、松开
    static var press: Animation { pick(.spring(duration: Time.press, bounce: 0)) }

    /// 动画起点的位移、缩放。开了「减弱动态效果」就是不挪、不缩
    static func shift(_ v: CGFloat) -> CGFloat { reduced ? 0 : v }
    static func scale(_ v: CGFloat) -> CGFloat { reduced ? 1 : v }
    /// 出现、消失的过渡：带着位移或缩放一起淡。开了「减弱动态效果」就只淡
    static func appear(_ move: AnyTransition) -> AnyTransition { reduced ? .opacity : move.combined(with: .opacity) }
}

/// 自己画样子的按钮按下时缩一点：`.buttonStyle(.press)`，不给底色，样子由按钮自己画。
/// 新系统的玻璃按钮自带按下的反馈，那种不要叠这个
struct PressStyle: ButtonStyle {
    var scale: CGFloat = 0.97
    func makeBody(configuration c: Configuration) -> some View {
        c.label.scaleEffect(c.isPressed ? Motion.scale(scale) : 1).animation(Motion.press, value: c.isPressed)
    }
}
extension ButtonStyle where Self == PressStyle {
    static var press: PressStyle { PressStyle() }
    static func press(_ scale: CGFloat) -> PressStyle { PressStyle(scale: scale) }
}
