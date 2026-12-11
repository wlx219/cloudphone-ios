import Foundation

// MARK: - 服务端地址

struct ServerEndpoint {
    let secure: Bool
    let host: String
    let port: Int

    static let defaultPort = 8443

    var httpBase: String { "\(secure ? "https" : "http")://\(hostForURL):\(port)" }
    var wsBase: String { "\(secure ? "wss" : "ws")://\(hostForURL):\(port)" }

    private var hostForURL: String {
        host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
    }

    func url(_ path: String) -> String {
        httpBase + (path.hasPrefix("/") ? path : "/" + path)
    }

    func wsUrl(_ path: String) -> String {
        wsBase + (path.hasPrefix("/") ? path : "/" + path)
    }

    var serialized: String { "\(secure ? "https" : "http")://\(hostForURL):\(port)" }

    static func parse(_ input: String?) -> ServerEndpoint? {
        var raw = input?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if raw.isEmpty { return nil }
        if !raw.contains("://") { raw = "https://" + raw }
        guard let url = URLComponents(string: raw),
              let scheme = url.scheme?.lowercased(),
              ["https", "wss", "http", "ws"].contains(scheme),
              url.user == nil,
              let host = url.host, !host.isEmpty else { return nil }
        let secure = scheme == "https" || scheme == "wss"
        let port = url.port ?? defaultPort
        return ServerEndpoint(secure: secure, host: host.lowercased(), port: port)
    }
}

// MARK: - 认证与用户

struct LoginResponse: Codable {
    let token: String
    let username: String
    let role: String

    enum CodingKeys: String, CodingKey { case token, username, role }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        token = try c.decode(String.self, forKey: .token)
        username = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
        role = try c.decodeIfPresent(String.self, forKey: .role) ?? "user"
    }
}

struct UserPolicy: Codable {
    var forbidBitrate: Bool = false
    var forbidFps: Bool = false
    var forbidResolution: Bool = false
    var forbidAudio: Bool = false
    var forbidFilePush: Bool = false
    var forbidTerminal: Bool = false
    var forbidShare: Bool = false

    enum CodingKeys: String, CodingKey {
        case forbidBitrate = "forbid_bitrate"
        case forbidFps = "forbid_fps"
        case forbidResolution = "forbid_resolution"
        case forbidAudio = "forbid_audio"
        case forbidFilePush = "forbid_file_push"
        case forbidTerminal = "forbid_terminal"
        case forbidShare = "forbid_share"
    }

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        forbidBitrate = try c.decodeIfPresent(Bool.self, forKey: .forbidBitrate) ?? false
        forbidFps = try c.decodeIfPresent(Bool.self, forKey: .forbidFps) ?? false
        forbidResolution = try c.decodeIfPresent(Bool.self, forKey: .forbidResolution) ?? false
        forbidAudio = try c.decodeIfPresent(Bool.self, forKey: .forbidAudio) ?? false
        forbidFilePush = try c.decodeIfPresent(Bool.self, forKey: .forbidFilePush) ?? false
        forbidTerminal = try c.decodeIfPresent(Bool.self, forKey: .forbidTerminal) ?? false
        forbidShare = try c.decodeIfPresent(Bool.self, forKey: .forbidShare) ?? false
    }
}

// MARK: - 设备

struct DisplayInfo: Codable {
    let width: Int
    let height: Int
    let streamId: String?
    let isTouch: Bool

    enum CodingKeys: String, CodingKey {
        // 服务器返回的字段是 x_res / y_res / stream_id / is_touch
        case width = "x_res"
        case height = "y_res"
        case streamId = "stream_id"
        case isTouch = "is_touch"
        // 兼容可能的 width/height 命名
        case altWidth = "width"
        case altHeight = "height"
    }

    init(width: Int, height: Int, streamId: String? = nil, isTouch: Bool = true) {
        self.width = width
        self.height = height
        self.streamId = streamId
        self.isTouch = isTouch
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        width = try c.decodeIfPresent(Int.self, forKey: .width)
            ?? c.decodeIfPresent(Int.self, forKey: .altWidth) ?? 1080
        height = try c.decodeIfPresent(Int.self, forKey: .height)
            ?? c.decodeIfPresent(Int.self, forKey: .altHeight) ?? 1920
        streamId = try c.decodeIfPresent(String.self, forKey: .streamId)
        isTouch = try c.decodeIfPresent(Bool.self, forKey: .isTouch) ?? true
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(width, forKey: .width)
        try c.encode(height, forKey: .height)
        try c.encodeIfPresent(streamId, forKey: .streamId)
        try c.encode(isTouch, forKey: .isTouch)
    }
}

struct DeviceInfo: Codable {
    let model: String
    let brand: String
    let androidVersion: String
    let cpuAbi: String
    let memTotalMb: Int64
    let isEmulator: Bool
    let agentVersion: String
    let displays: [DisplayInfo]
    let videoCodecs: [String]

    enum CodingKeys: String, CodingKey {
        case model, brand
        case androidVersion = "android_version"
        case cpuAbi = "cpu_abi"
        case memTotalMb = "mem_total_mb"
        case isEmulator = "is_emulator"
        case agentVersion = "agent_version"
        case displays
        case videoCodecs = "video_codecs"
    }

    init() {
        model = ""; brand = ""; androidVersion = ""; cpuAbi = ""
        memTotalMb = 0; isEmulator = false; agentVersion = ""
        displays = []; videoCodecs = ["h264"]
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? ""
        brand = try c.decodeIfPresent(String.self, forKey: .brand) ?? ""
        androidVersion = try c.decodeIfPresent(String.self, forKey: .androidVersion) ?? ""
        cpuAbi = try c.decodeIfPresent(String.self, forKey: .cpuAbi) ?? ""
        memTotalMb = try c.decodeIfPresent(Int64.self, forKey: .memTotalMb) ?? 0
        isEmulator = try c.decodeIfPresent(Bool.self, forKey: .isEmulator) ?? false
        agentVersion = try c.decodeIfPresent(String.self, forKey: .agentVersion) ?? ""
        displays = try c.decodeIfPresent([DisplayInfo].self, forKey: .displays) ?? []
        videoCodecs = try c.decodeIfPresent([String].self, forKey: .videoCodecs) ?? ["h264"]
    }

    var primaryDisplay: DisplayInfo? { displays.first }
    var title: String { [brand, model].filter { !$0.isEmpty }.joined(separator: " ") }
}

struct Device: Codable, Identifiable {
    let id: String
    let online: Bool
    let screenState: String
    let clientCount: Int
    let alias: String
    let info: DeviceInfo

    enum CodingKeys: String, CodingKey {
        case id = "device_id"          // 服务器 REST 返回的键是 device_id
        case online, alias
        case info = "device_info"      // 服务器返回 device_info
        case screenState = "screen_state"
        case clientCount = "client_count"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        online = try c.decodeIfPresent(Bool.self, forKey: .online) ?? false
        screenState = try c.decodeIfPresent(String.self, forKey: .screenState) ?? ""
        clientCount = try c.decodeIfPresent(Int.self, forKey: .clientCount) ?? 0
        alias = try c.decodeIfPresent(String.self, forKey: .alias) ?? ""
        info = try c.decodeIfPresent(DeviceInfo.self, forKey: .info) ?? DeviceInfo()
    }

    var displayName: String { alias.isEmpty ? id : alias }
    var inUse: Bool { clientCount > 0 }
}

// MARK: - 会话错误

enum APIError: Error, LocalizedError {
    case unauthorized(String)
    case forbidden(String)
    case http(Int, String)
    case business(Int, String)
    case parse(String)
    case network(String)
    case untrustedCertificate(String)

    var errorDescription: String? {
        switch self {
        case .unauthorized(let m): return m.isEmpty ? "登录已失效，请重新登录" : m
        case .forbidden(let m): return m.isEmpty ? "无权限执行此操作" : m
        case .http(let code, let m): return "\(m) (HTTP \(code))"
        case .business(_, let m): return m
        case .parse(let m): return "数据解析失败: \(m)"
        case .network(let m): return "网络错误: \(m)"
        case .untrustedCertificate(let m): return "证书不受信任: \(m)"
        }
    }
}
