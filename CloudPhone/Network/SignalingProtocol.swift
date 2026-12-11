import Foundation

// MARK: - 数据结构

struct IceServerSpec {
    let urls: [String]
    let username: String?
    let credential: String
}

struct CandidateSpec {
    let sdpMid: String?
    let sdpMLineIndex: Int32
    let candidate: String
}

// MARK: - 出站消息构造

enum SignalingProtocol {

    static func connect(deviceId: String) -> String {
        // 官方客户端 connect 同时携带 message_type 和 type 两个字段
        json(["message_type": "connect", "type": "connect", "device_id": deviceId])
    }

    static func ping() -> String { "{\"type\":\"ping\"}" }

    /// 请求 Offer（收到 config 后立即发送）
    static func requestOffer(deviceId: String,
                             scrcpyOptions: [String: Any],
                             resumeKey: String? = nil,
                             window: [String: Any]? = nil) -> String {
        var payload: [String: Any] = [
            "type": "request-offer",
            "ip_preference": "auto",
            "scrcpy_options": scrcpyOptions
        ]
        if let resumeKey = resumeKey { payload["projection_resume_key"] = resumeKey }
        if let window = window { payload["app_window"] = window }
        return forward(deviceId: deviceId, payload: payload)
    }

    /// 官方 Web 客户端所有业务消息均经 forward 包裹发送；
    /// 2026-12-11 探针实测：裸 answer/ice-candidate 会被服务端静默丢弃（ICE 永远停在 new）
    static func answer(deviceId: String, sdp: String) -> String {
        forward(deviceId: deviceId, payload: ["type": "answer", "sdp": sdp])
    }

    static func candidate(deviceId: String, c: CandidateSpec) -> String {
        forward(deviceId: deviceId, payload: [
            "type": "ice-candidate",
            "candidate": [
                "candidate": c.candidate,
                "sdpMLineIndex": c.sdpMLineIndex,
                "sdpMid": c.sdpMid ?? "0"
            ]
        ])
    }

    static func forward(deviceId: String, payload: [String: Any]) -> String {
        json(["message_type": "forward", "device_id": deviceId, "payload": payload])
    }

    static func closeVideoSession(deviceId: String) -> String {
        forward(deviceId: deviceId, payload: ["type": "close-video-session"])
    }

    static func projectionEnd(deviceId: String, resumeKey: String) -> String {
        forward(deviceId: deviceId, payload: [
            "type": "projection-end",
            "projection_resume_key": resumeKey
        ])
    }

    // MARK: - scrcpy 参数

    static func scrcpyOptions(videoCodec: String = "h264",
                              maxFps: Int = 30,
                              maxSize: Int = 1280,
                              bitrateMbps: Int = 4) -> [String: Any] {
        var o: [String: Any] = [
            "max_fps": maxFps,
            "max_size": maxSize,
            "bitrate": bitrateMbps * 1_000_000,
            "min_bitrate": 1_000_000,
            "max_bitrate": 6_000_000,
            "bwe": true,
            "audio": false,
            "audio_gain": 1,
            "audio_source": "output",
            "audio_dup": true,
            "audio_low_latency": false,
            "power_off": false,
            "stay_awake": false,
            "video_source": "display",   // 必须显式传，否则 Agent 可能残留 camera 模式
            "video_codec": videoCodec
        ]
        if videoCodec != "h264" {
            o["video_codec_options"] = ""
        }
        return o
    }

    // MARK: - 解析

    struct Inbound {
        let type: String              // 标准化后的类型
        let payload: [String: Any]    // 业务数据
    }

    /// 解析服务端入站消息，统一成 {type, payload}
    static func parse(_ text: String) -> Inbound? {
        guard let obj = jsonDict(text) else { return nil }
        let outerType = (obj["message_type"] as? String ?? "").isEmpty
            ? (obj["type"] as? String ?? "")
            : (obj["message_type"] as? String ?? "")

        // pong
        if outerType == "pong" { return Inbound(type: "pong", payload: obj) }

        // 直接下发的 offer/answer/ice-candidate（兼容旧服务端）
        if ["offer", "answer", "ice-candidate"].contains(outerType) {
            return Inbound(type: outerType, payload: obj)
        }

        // config
        if outerType == "config" { return Inbound(type: "config", payload: obj) }

        // device_info
        if outerType == "device_info" { return Inbound(type: "device_info", payload: obj) }

        // error
        if outerType == "error" { return Inbound(type: "error", payload: obj) }

        // device_msg：payload 里还有一层 type
        if outerType == "device_msg", let payload = obj["payload"] as? [String: Any] {
            let innerType = payload["type"] as? String ?? ""
            return Inbound(type: innerType, payload: payload)
        }

        return nil
    }

    static func parseIceServers(_ obj: [String: Any]) -> [IceServerSpec] {
        guard let arr = obj["ice_servers"] as? [[String: Any]] else { return [] }
        return arr.compactMap { item in
            let urls: [String]
            if let u = item["urls"] as? [String] { urls = u }
            else if let u = item["urls"] as? String { urls = [u] }
            else if let u = item["url"] as? String { urls = [u] }
            else { return nil }
            if urls.isEmpty { return nil }
            return IceServerSpec(
                urls: urls,
                username: item["username"] as? String,
                credential: (item["credential"] as? String) ?? ""
            )
        }
    }

    static func parseCandidate(_ payload: [String: Any]) -> CandidateSpec? {
        let c: [String: Any]
        if let inner = payload["candidate"] as? [String: Any] { c = inner }
        else { c = payload }
        guard let sdp = c["candidate"] as? String, !sdp.isEmpty else { return nil }
        let mid = (c["sdpMid"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? (c["mid"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let idx = (c["sdpMLineIndex"] as? Int).map(Int32.init) ?? 0
        return CandidateSpec(sdpMid: mid, sdpMLineIndex: idx, candidate: sdp)
    }

    private static func json(_ obj: [String: Any]) -> String {
        // 这些字典全部由代码内部构造，序列化失败属于开发期错误，直接抛出而非静默返回 {}
        let data = try! JSONSerialization.data(withJSONObject: obj, options: [])
        return String(data: data, encoding: .utf8)!
    }

    private static func jsonDict(_ text: String) -> [String: Any]? {
        guard let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return obj
    }
}
