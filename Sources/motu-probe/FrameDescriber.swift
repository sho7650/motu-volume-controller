import Foundation
import MOTUProtocol

/// 受信フレームを人が読める 1 行に変換する。
enum FrameDescriber {
    static func describe(_ frame: Frame) -> String {
        let label = "\(ParameterID.name(of: frame.id))[\(frame.index)]"
        return "\(label) = \(decodedValue(frame)) (raw \(hex(frame.value)))"
    }

    private static func decodedValue(_ frame: Frame) -> String {
        switch frame.id {
        case ParameterID.mainTrim:
            return result { try MainVolume.decode(frame.value).displayText }
        case ParameterID.muteEnable:
            return result { "\(try MuteState.decode(frame.value)) (1=muted は推測)" }
        case ParameterID.mainGroup:
            return result { "bits \(try MonitorGroup.decode(frame.value).bits)" }
        case ParameterID.apiVersion:
            return result { "\(try decodeUInt16(frame.value))" }
        case ParameterID.modelID:
            return "\"\(decodeString(frame.value))\""
        default:
            return frame.value.count <= 4 ? "\(frame.value.map(Int.init))" : "\(frame.value.count) bytes"
        }
    }

    private static func result(_ body: () throws -> String) -> String {
        do {
            return try body()
        } catch {
            return "⚠️ 解読失敗: \(error)"
        }
    }

    static func hex(_ bytes: [UInt8], limit: Int = 16) -> String {
        let shown = bytes.prefix(limit).map { String(format: "%02x", $0) }.joined(separator: " ")
        return bytes.count > limit ? "\(shown) …(\(bytes.count) bytes)" : shown
    }
}
