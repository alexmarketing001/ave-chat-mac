import Foundation
import Observation

/// 一张正在发的图传到哪了。按发送编号单独放（见 ChatStore.upload），不写进 Outgoing：写进去的话每走 1% 整张列表都要重算一遍
@MainActor @Observable public final class UploadState {
    /// 传了多少（0…1）。是交给系统网络层的，不是服务器收到的
    public private(set) var share = 0.0
    /// 整个传完了：服务器可能已经发进群，不能再取消，只能等结果
    public private(set) var gone = false
    /// 环上画多少：留 15% 给「传完了，等服务器回话」那一段
    public nonisolated static let most = 0.85
    public var shown: Double { share * Self.most }
    func restart() { if share != 0 { share = 0 }; if gone { gone = false } }
    func note(_ p: Double) { if p > share { share = min(1, p) }; if p >= 1, !gone { gone = true } }
}
