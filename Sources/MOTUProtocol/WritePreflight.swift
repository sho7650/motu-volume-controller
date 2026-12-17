/// 書き込み判断に必要な機器状態。受信フレームから不変に組み立てる。
public struct DeviceSnapshot: Equatable, Sendable {
    public static let supportedAPIVersion: UInt16 = 10
    public static let supportedModelID = "UL5L"

    public private(set) var apiVersion: UInt16?
    public private(set) var modelID: String?
    public private(set) var mainVolume: MainVolume?
    public private(set) var mute: MuteState?
    public private(set) var decodeErrors: [String] = []

    public init() {}

    public var isComplete: Bool {
        apiVersion != nil && modelID != nil && mainVolume != nil && mute != nil
    }

    public var compatibilityProblem: String? {
        if let apiVersion, apiVersion != Self.supportedAPIVersion {
            return "API バージョン \(apiVersion)（対応: \(Self.supportedAPIVersion)）"
        }
        if let modelID, modelID != Self.supportedModelID {
            return "モデル \(modelID)（対応: \(Self.supportedModelID)）"
        }
        return nil
    }

    /// フレームを反映した新しいスナップショットを返す。不正な値は捨ててエラーを記録する。
    public func applying(_ frame: Frame) -> DeviceSnapshot {
        guard frame.index == 0 else { return self }
        var next = self
        do {
            switch frame.id {
            case ParameterID.apiVersion:
                next.apiVersion = try decodeUInt16(frame.value)
            case ParameterID.modelID:
                next.modelID = decodeString(frame.value)
            case ParameterID.mainTrim:
                next.mainVolume = nil
                next.mainVolume = try MainVolume.decode(frame.value)
            case ParameterID.muteEnable:
                next.mute = nil
                next.mute = try MuteState.decode(frame.value)
            default:
                return self
            }
        } catch {
            next.decodeErrors.append("\(ParameterID.name(of: frame.id)): \(error)")
        }
        return next
    }
}

public enum PreflightError: Error, Equatable, Sendable {
    case incomplete
    case invalidResponse
    case incompatible(String)
    case volumeChanged(confirmed: MainVolume, latest: MainVolume)
    case cannotDecrease(VolumeWriteError)
}

/// 送信直前の最終チェック。すべて満たす場合だけ送信メッセージを返す。
public enum WritePreflight {
    public static func check(
        snapshot: DeviceSnapshot,
        confirmed: MainVolume
    ) -> Result<MainVolumeDownMessage, PreflightError> {
        guard snapshot.decodeErrors.isEmpty else { return .failure(.invalidResponse) }
        guard snapshot.isComplete, let latest = snapshot.mainVolume else { return .failure(.incomplete) }
        if let problem = snapshot.compatibilityProblem { return .failure(.incompatible(problem)) }
        guard latest == confirmed else {
            return .failure(.volumeChanged(confirmed: confirmed, latest: latest))
        }
        do {
            return .success(try MainVolumeDownMessage(current: latest))
        } catch {
            return .failure(.cannotDecrease(error))
        }
    }
}
