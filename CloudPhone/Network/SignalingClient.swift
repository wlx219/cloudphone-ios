import Foundation

/// 信令 WebSocket 客户端
final class SignalingClient: NSObject, URLSessionWebSocketDelegate {

    weak var delegate: SignalingClientDelegate?
    private let endpoint: ServerEndpoint
    private let deviceId: String
    private let authToken: String?
    private let shareToken: String?
    private let sharePwd: String?
    private var webSocket: URLSessionWebSocketTask?
    private var pingTimer: Timer?
    private var closedByUs = false

    init(endpoint: ServerEndpoint,
         deviceId: String,
         authToken: String? = nil,
         shareToken: String? = nil,
         sharePwd: String? = nil,
         delegate: SignalingClientDelegate) {
        self.endpoint = endpoint
        self.deviceId = deviceId
        self.authToken = authToken
        self.shareToken = shareToken
        self.sharePwd = sharePwd
        self.delegate = delegate
    }

    func connect() {
        var urlString = endpoint.wsUrl("/connect_client")
        var headers: [String: String] = [:]

        if let share = shareToken {
            // 卡密访客：query 参数鉴权
            urlString += "?share_token=" + encode(share)
            if let pwd = sharePwd, !pwd.isEmpty {
                urlString += "&share_pwd=" + encode(pwd)
            }
        } else if let token = authToken {
            // 注册用户：官方客户端用 ?token= query 参数鉴权（header 作为双保险）
            urlString += "?token=" + encode(token)
            headers["Authorization"] = "Bearer \(token)"
        }

        guard let url = URL(string: urlString) else {
            delegate?.onClosed(APIError.parse("信令 URL 构造失败"), httpCode: nil)
            return
        }

        var req = URLRequest(url: url)
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 0
        let session = URLSession(configuration: config,
                                 delegate: PinningDelegate(endpoint: endpoint),
                                 delegateQueue: nil)
        let ws = session.webSocketTask(with: req)
        ws.delegate = self
        self.webSocket = ws
        ws.resume()

        receiveLoop()
        // connect 消息在 didOpenWithProtocol 回调里发送（不能用固定延迟——
        // 蜂窝网络下 TLS 握手经常超过 0.2s，导致发送静默失败）
    }

    /// WS 就绪后立即发 connect 并启动心跳
    private func onOpened() {
        guard let ws = webSocket else { return }
        ws.send(.string(SignalingProtocol.connect(deviceId: deviceId))) { [weak self] error in
            if let error = error {
                NSLog("connect 消息发送失败: \(error.localizedDescription)")
            }
        }
        startPing()
    }

    func send(_ text: String) {
        webSocket?.send(.string(text)) { [weak self] error in
            if let error = error {
                NSLog("信令发送失败: \(error.localizedDescription)")
            }
            _ = self
        }
    }

    func close() {
        closedByUs = true
        stopPing()
        webSocket?.cancel(with: .goingAway, reason: nil)
        webSocket = nil
    }

    // MARK: - 接收循环

    private func receiveLoop() {
        webSocket?.receive { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let message):
                switch message {
                case .string(let text):
                    if let inbound = SignalingProtocol.parse(text), inbound.type != "pong" {
                        self.delegate?.onMessage(inbound)
                    }
                case .data(let data):
                    if let text = String(data: data, encoding: .utf8),
                       let inbound = SignalingProtocol.parse(text), inbound.type != "pong" {
                        self.delegate?.onMessage(inbound)
                    }
                @unknown default: break
                }
                self.receiveLoop()
            case .failure(let error):
                self.stopPing()
                if !self.closedByUs {
                    self.delegate?.onClosed(APIError.network(error.localizedDescription), httpCode: nil)
                }
            }
        }
    }

    // MARK: - 心跳

    private func startPing() {
        stopPing()
        pingTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            self?.send(SignalingProtocol.ping())
        }
    }

    private func stopPing() {
        pingTimer?.invalidate()
        pingTimer = nil
    }

    // MARK: - URLSessionWebSocketDelegate

    func urlSession(_ session: URLSession,
                    webSocketTask: URLSessionWebSocketTask,
                    didOpenWithProtocol protocol: String?) {
        onOpened()
        delegate?.onOpen()
    }

    func urlSession(_ session: URLSession,
                    webSocketTask: URLSessionWebSocketTask,
                    didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
                    reason: Data?) {
        stopPing()
        if !closedByUs { delegate?.onClosed(nil, httpCode: nil) }
    }

    private func encode(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? s
    }
}

protocol SignalingClientDelegate: AnyObject {
    func onOpen()
    func onMessage(_ message: SignalingProtocol.Inbound)
    func onClosed(_ error: APIError?, httpCode: Int?)
}
