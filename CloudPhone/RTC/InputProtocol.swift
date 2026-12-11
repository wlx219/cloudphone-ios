import Foundation

/// Android KeyEvent 常量（与 Android 端一致）
enum AndroidKey {
    static let HOME = 3
    static let BACK = 4
    static let VOLUME_UP = 24
    static let VOLUME_DOWN = 25
    static let POWER = 26
    static let TAB = 61
    static let ENTER = 66
    static let DEL = 67
    static let MENU = 82
    static let MEDIA_PLAY_PAUSE = 85
    static let PAGE_UP = 92
    static let PAGE_DOWN = 93
    static let ESCAPE = 111
    static let FORWARD_DEL = 112
    static let VOLUME_MUTE = 164
    static let APP_SWITCH = 187
    static let SCREENSHOT = 120
    static let NOTIFICATION = 83
    static let WAKEUP = 224
    static let SLEEP = 223
}

enum TouchAction: Int {
    case down = 0
    case up = 1
    case move = 2
    case cancel = 3
}

/// 输入协议编码 → input-channel DataChannel
final class InputProtocol {

    private let send: (String) -> Bool
    private let isViewOnly: () -> Bool
    private var seq: Int64 = 0
    private let lock = NSLock()

    init(send: @escaping (String) -> Bool, viewOnly: @escaping () -> Bool) {
        self.send = send
        self.isViewOnly = viewOnly
    }

    private func nextSeq() -> Int64 {
        lock.lock(); defer { lock.unlock() }
        seq += 1
        return seq
    }

    private func nowMs() -> Int64 {
        Int64(Date().timeIntervalSince1970 * 1000)
    }

    /// 坐标为视频帧像素坐标；w/h 为帧尺寸。cancel 按 up 发送，避免远端残留按下态
    func touch(pointerId: Int, action: TouchAction, x: Int, y: Int, w: Int, h: Int) -> Bool {
        if isViewOnly() || w <= 0 || h <= 0 { return false }
        let a = action == .cancel ? TouchAction.up : action
        return send(json([
            "type": "touch",
            "id": pointerId,
            "seq": nextSeq(),
            "client_ts_ms": nowMs(),
            "action": a.rawValue,
            "x": clamp(x, 0, w),
            "y": clamp(y, 0, h),
            "w": w,
            "h": h
        ]))
    }

    func key(_ keycode: Int, action: Int, repeatCount: Int = 0, meta: Int = 0) -> Bool {
        if isViewOnly() { return false }
        return send(json([
            "type": "inject_keycode",
            "action": action,
            "keycode": keycode,
            "repeat": repeatCount,
            "meta": meta
        ]))
    }

    /// 单击 = DOWN + UP
    func press(_ keycode: Int, meta: Int = 0) -> Bool {
        key(keycode, action: 0, meta: meta) && key(keycode, action: 1, meta: meta)
    }

    /// 长按 = DOWN + 20×repeat + UP
    func longPress(_ keycode: Int) -> Bool {
        if !key(keycode, action: 0) { return false }
        for i in 1...20 { _ = key(keycode, action: 0, repeatCount: i) }
        return key(keycode, action: 1)
    }

    /// 文本注入（非 ASCII 由 Agent 自动转剪贴板粘贴落屏，中文可用）
    func text(_ text: String) -> Bool {
        if isViewOnly() || text.isEmpty { return false }
        return send(json(["type": "inject_text", "text": text]))
    }

    func scroll(x: Int, y: Int, w: Int, h: Int, hScroll: Int, vScroll: Int) -> Bool {
        if isViewOnly() || w <= 0 || h <= 0 { return false }
        return send(json([
            "type": "inject_scroll",
            "seq": nextSeq(),
            "client_ts_ms": nowMs(),
            "x": x, "y": y, "w": w, "h": h,
            "scroll_h": hScroll, "scroll_v": vScroll
        ]))
    }

    func hardKeyboard(_ on: Bool) -> Bool {
        if isViewOnly() { return false }
        return send(json(["type": "hard_keyboard", "action": on ? "on" : "off"]))
    }

    private func clamp(_ v: Int, _ min: Int, _ max: Int) -> Int {
        Swift.min(Swift.max(v, min), max)
    }

    private func json(_ obj: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: []),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }
}

/// 剪贴板协议（可选功能）
final class ClipboardProtocol {
    private let send: (String) -> Bool
    private let enabled: () -> Bool
    private(set) var lastSynced: String?

    init(send: @escaping (String) -> Bool, enabled: @escaping () -> Bool) {
        self.send = send
        self.enabled = enabled
    }

    func push(_ text: String, paste: Bool = false, force: Bool = false) -> Bool {
        if !enabled() || text.isEmpty { return false }
        if !force && !paste && text == lastSynced { return false }
        let ok = send(json([
            "type": "set_clipboard", "text": text, "paste": paste, "source": "local"
        ]))
        if ok { lastSynced = text }
        return ok
    }

    func requestRemote() -> Bool {
        if !enabled() { return false }
        return send(json(["type": "get_clipboard"]))
    }

    func parseIncoming(_ raw: String, forceAccept: Bool = false) -> String? {
        if !enabled() { return nil }
        guard let data = raw.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              obj["type"] as? String == "clipboard",
              let text = obj["text"] as? String, !text.isEmpty else { return nil }
        if obj["source"] as? String == "keyboard" { return nil }
        if !forceAccept && text == lastSynced { return nil }
        lastSynced = text
        return text
    }

    private func json(_ obj: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: []),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }
}
