/// 調査で判明しているパラメーター ID（CueMix 5 v2.0.4 dev.js 由来）。
/// 実機で意味を検証するまで、名称は「候補」として扱うこと。
public enum ParameterID {
    public static let deviceVersion: UInt16 = 4
    public static let apiVersion: UInt16 = 8
    public static let modelID: UInt16 = 21
    public static let networkControlEnable: UInt16 = 26
    /// kMainTrim: Main Out（Monitor Group）音量の候補。index 0、1 バイト、raw = -dB。
    public static let mainTrim: UInt16 = 5011
    /// kMainGroup: Monitor Group メンバーのビットマスク（Int16）。
    public static let mainGroup: UInt16 = 5012
    public static let abEnable: UInt16 = 5015
    public static let aEnable: UInt16 = 5016
    public static let bEnable: UInt16 = 5017
    public static let monoEnable: UInt16 = 5018
    /// kMuteEnable: Main Out Mute の候補。1 バイト。
    public static let muteEnable: UInt16 = 5019
    /// koTrim: 出力トリム。index 10/11 が Phones。
    public static let outputTrim: UInt16 = 5000
    public static let meters: UInt16 = 6000
    public static let proxyMessage: UInt16 = 0xFFFE
    public static let proxyStatus: UInt16 = 0xFFFF

    /// プローブで常に表示する ID。
    public static let watched: Set<UInt16> = [
        deviceVersion, apiVersion, modelID, networkControlEnable,
        mainTrim, mainGroup, abEnable, aEnable, bEnable, monoEnable, muteEnable,
    ]

    public static func name(of id: UInt16) -> String {
        switch id {
        case deviceVersion: "kDevVersion"
        case apiVersion: "kAPIVersion"
        case modelID: "kModelID"
        case networkControlEnable: "kNetControlEnable"
        case mainTrim: "kMainTrim"
        case mainGroup: "kMainGroup"
        case abEnable: "kABEnable"
        case aEnable: "kAEnable"
        case bEnable: "kBEnable"
        case monoEnable: "kMonoEnable"
        case muteEnable: "kMuteEnable"
        case outputTrim: "koTrim"
        case meters: "meters"
        case proxyMessage: "proxyMessage"
        case proxyStatus: "proxyStatus"
        default: "id\(id)"
        }
    }
}
