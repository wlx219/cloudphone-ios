import Foundation
import WebRTC

// MARK: - 连接状态

enum ConnectionPhase {
    case signaling
    case waitingOffer
    case negotiating
    case connected
    case videoTrack      // 已收到远端视频轨（渲染前的里程碑）
    case interrupted
    case failed(String, Bool)   // message, retryable
    case closed
}

// MARK: - 会话代理

protocol RtcSessionDelegate: AnyObject {
    func onPhase(_ phase: ConnectionPhase)
    func onVideoSize(width: Int, height: Int)
    func onInputReady(_ ready: Bool)
    func onError(_ message: String)
}

/// 一次完整的 WebRTC 会话：信令 WS + PeerConnection + DataChannels
final class RtcSession: NSObject {

    weak var delegate: RtcSessionDelegate?

    private let endpoint: ServerEndpoint
    private let deviceId: String
    private let authToken: String?
    private let shareToken: String?
    private let sharePwd: String?
    private let factory: RTCPeerConnectionFactory

    private var signaling: SignalingClient?
    private var pc: RTCPeerConnection?
    private var peerConnectionDelegate: PcDelegate?

    private var pendingCandidates: [RTCIceCandidate] = []
    private var pendingOfferSdp: String?   // Agent 可能先于 config 推送 offer
    private var remoteDescriptionSet = false
    private var closed = false
    private var requestedCodec = "h264"
    private var didRequestOffer = false    // request-offer 只发一次，超时未收到 offer 再重发
    private var offerResendCount = 0
    private var offerResendWork: DispatchWorkItem?

    // DataChannels
    private var inputChannel: RTCDataChannel?
    private var fileChannel: RTCDataChannel?
    private var adbChannel: RTCDataChannel?

    private var connectTimeout: Timer?
    private var interruptTimer: Timer?
    private var firstFrameTimer: Timer?
    private var firstFrameReceived = false
    private var trackReceived = false
    private var frameWidth = 0
    private var frameHeight = 0

    private let queue = DispatchQueue(label: "com.cloudphone.rtc", qos: .userInitiated)

    lazy var input: InputProtocol = InputProtocol(
        send: { [weak self] text in self?.sendInputChannel(text) ?? false },
        viewOnly: { false }
    )

    init(endpoint: ServerEndpoint,
         deviceId: String,
         authToken: String?,
         shareToken: String?,
         sharePwd: String?,
         delegate: RtcSessionDelegate) {
        self.endpoint = endpoint
        self.deviceId = deviceId
        self.authToken = authToken
        self.shareToken = shareToken
        self.sharePwd = sharePwd
        self.delegate = delegate

        // GoogleWebRTC 要求初始化 SSL，且 factory 必须复用单例
        // （重复创建 factory 会导致 peerConnection 卡死）
        RtcSession.initializeSSLOnce()
        self.factory = RtcSession.sharedFactory
    }

    private static let sharedFactory: RTCPeerConnectionFactory = {
        RTCPeerConnectionFactory(
            encoderFactory: RTCDefaultVideoEncoderFactory(),
            decoderFactory: RTCDefaultVideoDecoderFactory()
        )
    }()

    private static let sslInit: Bool = RTCInitializeSSL()
    private static func initializeSSLOnce() {
        if !sslInit { NSLog("RTCInitializeSSL 失败") }
    }

    // MARK: - 生命周期

    func start() {
        queue.async { [weak self] in
            guard let self = self, !self.closed else { return }
            self.delegate?.onPhase(.signaling)

            DispatchQueue.main.async {
                self.connectTimeout = Timer.scheduledTimer(withTimeInterval: 25, repeats: false) { [weak self] _ in
                    guard let self = self, !self.closed else { return }
                    self.fail("连接超时，设备可能离线或网络受限", retryable: true)
                }
            }

            self.signaling = SignalingClient(
                endpoint: self.endpoint,
                deviceId: self.deviceId,
                authToken: self.authToken,
                shareToken: self.shareToken,
                sharePwd: self.sharePwd,
                delegate: self
            )
            self.signaling?.connect()
        }
    }

    func close(endProjection: Bool = false) {
        if endProjection && !closed {
            signaling?.send(SignalingProtocol.projectionEnd(deviceId: deviceId, resumeKey: ""))
        }
        teardown(.closed)
    }

    private func teardown(_ phase: ConnectionPhase) {
        if closed { return }
        closed = true

        offerResendWork?.cancel()
        offerResendWork = nil

        DispatchQueue.main.async { [weak self] in
            self?.connectTimeout?.invalidate()
            self?.interruptTimer?.invalidate()
            self?.firstFrameTimer?.invalidate()
        }

        signaling?.send(SignalingProtocol.closeVideoSession(deviceId: deviceId))
        signaling?.close()
        signaling = nil

        inputChannel?.close()
        fileChannel?.close()
        adbChannel?.close()
        inputChannel = nil; fileChannel = nil; adbChannel = nil

        pc?.close()
        pc = nil
        peerConnectionDelegate = nil

        delegate?.onPhase(phase)
    }

    private func fail(_ message: String, retryable: Bool) {
        guard !closed else { return }
        delegate?.onError(message)
        teardown(.failed(message, retryable))
    }

    // MARK: - 输入通道发送

    private func sendInputChannel(_ text: String) -> Bool {
        guard let ch = inputChannel, ch.readyState == .open else { return false }
        ch.sendData(RTCDataBuffer(data: Data(text.utf8), isBinary: false))
        return true
    }

    // MARK: - 创建 PeerConnection

    private func createPeerConnection(iceServers: [IceServerSpec]) {
        guard pc == nil else { return }

        let rtcConfig = RTCConfiguration()
        rtcConfig.sdpSemantics = .unifiedPlan
        rtcConfig.bundlePolicy = .maxBundle
        rtcConfig.rtcpMuxPolicy = .require
        rtcConfig.continualGatheringPolicy = .gatherContinually
        rtcConfig.tcpCandidatePolicy = .enabled
        rtcConfig.keyType = .ECDSA
        rtcConfig.iceServers = iceServers.map { spec in
            RTCIceServer(urlStrings: spec.urls,
                         username: spec.username,
                         credential: spec.credential)
        }

        let delegateObj = PcDelegate(session: self)
        peerConnectionDelegate = delegateObj
        let connection = factory.peerConnection(with: rtcConfig,
                                                constraints: RTCMediaConstraints(mandatoryConstraints: nil,
                                                                                 optionalConstraints: nil),
                                                delegate: delegateObj)
        pc = connection

        // 本端 DataChannel 必须在协商前创建
        let cfg = RTCDataChannelConfiguration()
        cfg.isOrdered = true
        fileChannel = connection.dataChannel(forLabel: "file-channel", configuration: cfg)
        adbChannel = connection.dataChannel(forLabel: "adb-channel", configuration: cfg)
    }

    // MARK: - 请求 Offer

    private func sendRequestOffer() {
        let options = SignalingProtocol.scrcpyOptions(videoCodec: requestedCodec)
        NSLog("[CP] 发送 request-offer (resend=\(offerResendCount))")
        signaling?.send(SignalingProtocol.requestOffer(deviceId: deviceId, scrcpyOptions: options))
    }

    /// 只发一次；WS 打开即发（connect 与 request-offer 同一 WS 顺序送达，服务端按序处理）
    private func requestVideoOfferOnce() {
        guard !didRequestOffer else { return }
        didRequestOffer = true
        sendRequestOffer()
        scheduleOfferResend()
    }

    /// 强制重发（编码器回退等场景）
    private func requestVideoOfferForce() {
        didRequestOffer = true
        sendRequestOffer()
        scheduleOfferResend()
    }

    /// 保险：8s 内没收到 offer 则重发 request-offer（最多 2 次）
    private func scheduleOfferResend() {
        offerResendWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, !self.closed else { return }
            guard self.offerResendCount < 2 else { return }
            self.offerResendCount += 1
            NSLog("[CP] 8s 未收到 offer，重发 request-offer #\(self.offerResendCount)")
            self.sendRequestOffer()
            self.scheduleOfferResend()
        }
        offerResendWork = work
        queue.asyncAfter(deadline: .now() + 8, execute: work)
    }

    // MARK: - SDP 处理

    private func handleRemoteOffer(_ sdp: String) {
        guard let pc = pc else { return }

        delegate?.onPhase(.negotiating)

        pc.setRemoteDescription(RTCSessionDescription(type: .offer, sdp: sdp)) { [weak self] error in
            guard let self = self else { return }
            if let error = error {
                self.fail("SDP 协商失败: \(error.localizedDescription)", retryable: true)
                return
            }
            self.onRemoteSet()

            pc.answer(for: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)) { answer, error in
                if let error = error {
                    self.fail("创建 Answer 失败: \(error.localizedDescription)", retryable: true)
                    return
                }
                guard let answer = answer else { return }
                pc.setLocalDescription(answer) { error in
                    if let error = error {
                        self.fail("设置本地 Answer 失败: \(error.localizedDescription)", retryable: true)
                        return
                    }
                    self.signaling?.send(SignalingProtocol.answer(deviceId: self.deviceId, sdp: answer.sdp))
                }
            }
        }
    }

    private func onRemoteSet() {
        remoteDescriptionSet = true
        for candidate in pendingCandidates {
            pc?.add(candidate)
        }
        pendingCandidates.removeAll()
    }

    private func addRemoteCandidate(_ spec: CandidateSpec) {
        let candidate = RTCIceCandidate(sdp: spec.candidate,
                                        sdpMLineIndex: spec.sdpMLineIndex,
                                        sdpMid: spec.sdpMid ?? "0")
        if !remoteDescriptionSet {
            pendingCandidates.append(candidate)
        } else {
            pc?.add(candidate)
        }
    }

    /// 本地 ICE candidate 上报信令（由 PcDelegate 回调）
    fileprivate func sendLocalCandidate(_ candidate: RTCIceCandidate) {
        let spec = CandidateSpec(sdpMid: candidate.sdpMid,
                                 sdpMLineIndex: candidate.sdpMLineIndex,
                                 candidate: candidate.sdp)
        signaling?.send(SignalingProtocol.candidate(deviceId: deviceId, c: spec))
    }

    // MARK: - 连接成功

    fileprivate func onConnected() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.closed else { return }
            self.connectTimeout?.invalidate()
            self.interruptTimer?.invalidate()
            self.delegate?.onPhase(.connected)

            if self.firstFrameTimer == nil && !self.firstFrameReceived {
                self.firstFrameTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: false) { [weak self] _ in
                    guard let self = self, !self.closed, !self.firstFrameReceived else { return }
                    // 诊断信息：区分「没收到视频轨」和「收到轨但解不出帧」
                    let detail = self.trackReceived
                        ? "视频轨已到达但解码未出帧（编码器/解码器问题）"
                        : "始终未收到视频轨（SDP 协商或转发问题）"
                    self.fail("已连接但没有收到画面：\(detail)", retryable: true)
                }
            }
        }
    }

    fileprivate func onIceStateChanged(_ state: RTCIceConnectionState) {
        switch state {
        case .connected, .completed:
            onConnected()
        case .disconnected:
            delegate?.onPhase(.interrupted)
            DispatchQueue.main.async { [weak self] in
                self?.interruptTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: false) { [weak self] _ in
                    guard let self = self, !self.closed else { return }
                    self.fail("网络中断", retryable: true)
                }
            }
        case .failed:
            fail("网络穿透失败，请检查网络或配置 TURN 中继", retryable: true)
        default:
            break
        }
    }

    fileprivate func onTrack(_ track: RTCMediaStreamTrack) {
        if let video = track as? RTCVideoTrack {
            trackReceived = true
            delegate?.onPhase(.videoTrack)
            // 主线程发通知，避免后台线程修改 SwiftUI @State
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .cloudPhoneVideoTrack, object: video)
            }
            // 首帧由 VideoView 的 renderFrame 回调通知标记（见 markFirstFrame）
        }
    }

    /// 由 VideoView 收到真实视频帧时调用
    func markFirstFrame() {
        if !firstFrameReceived {
            firstFrameReceived = true
            DispatchQueue.main.async { [weak self] in self?.firstFrameTimer?.invalidate() }
        }
    }

    fileprivate func onDataChannel(_ channel: RTCDataChannel) {
        if channel.label == "input-channel" {
            inputChannel = channel
            channel.delegate = self
            delegate?.onInputReady(channel.readyState == .open)
        } else if channel.label == "clipboard-channel" {
            channel.delegate = self
        }
    }

    func attachVideoSink(_ sink: RTCVideoRenderer) {
        // 由 StreamView 调用，通过通知拿到 track 后 add(sink)
    }
}

// MARK: - SignalingClientDelegate

extension RtcSession: SignalingClientDelegate {

    func onOpen() {
        delegate?.onPhase(.waitingOffer)
        // WS 就绪后立即请求 offer，不等 config（config 只用于补充 ice_servers）
        queue.async { [weak self] in
            self?.requestVideoOfferOnce()
        }
    }

    func onMessage(_ msg: SignalingProtocol.Inbound) {
        queue.async { [weak self] in
            guard let self = self, !self.closed else { return }

            switch msg.type {
            case "config":
                let servers = SignalingProtocol.parseIceServers(msg.payload)
                self.createPeerConnection(iceServers: servers)
                if let sdp = self.pendingOfferSdp {
                    // Agent 已经先推了 offer，立即协商
                    self.pendingOfferSdp = nil
                    self.handleRemoteOffer(sdp)
                } else {
                    // offer 尚未到（request-offer 已在 onOpen 发过，这里兜底）
                    self.requestVideoOfferOnce()
                    self.delegate?.onPhase(.waitingOffer)
                }

            case "offer":
                self.offerResendWork?.cancel()
                guard let sdp = msg.payload["sdp"] as? String, !sdp.isEmpty else { return }
                if self.pc != nil {
                    self.handleRemoteOffer(sdp)
                } else {
                    // PeerConnection 还没建好（config 未到），先缓存
                    self.pendingOfferSdp = sdp
                }

            case "answer":
                guard let sdp = msg.payload["sdp"] as? String, !sdp.isEmpty else { return }
                self.pc?.setRemoteDescription(RTCSessionDescription(type: .answer, sdp: sdp)) { [weak self] error in
                    if let error = error { self?.fail("设置远端 Answer 失败: \(error.localizedDescription)", retryable: true) }
                    else { self?.onRemoteSet() }
                }

            case "ice-candidate":
                if let spec = SignalingProtocol.parseCandidate(msg.payload) {
                    self.addRemoteCandidate(spec)
                }

            case "scrcpy_error":
                let message = msg.payload["message"] as? String ?? "未知错误"
                if self.requestedCodec != "h264" && message.contains("encoder") {
                    self.requestedCodec = "h264"
                    self.requestVideoOfferForce()
                } else {
                    self.fail(message, retryable: false)
                }

            case "error":
                let code = msg.payload["code"] as? String ?? ""
                let message = (msg.payload["error"] as? String ?? msg.payload["msg"] as? String) ?? "服务器错误"
                self.fail(code == "SHARE_IN_USE" ? "该分享正被其他访客使用" : message,
                          retryable: code != "SHARE_IN_USE")

            case "projection_status":
                let state = msg.payload["state"] as? String ?? ""
                let messages = ["rejected": "手机用户未同意共享屏幕", "expired": "投屏请求已超时",
                                "busy": "手机正在处理其他请求", "failed": "手机未能启动共享"]
                if let m = messages[state] { self.fail(m, retryable: false) }

            default:
                break
            }
        }
    }

    func onClosed(_ error: APIError?, httpCode: Int?) {
        if httpCode == 401 || httpCode == 403 {
            fail("登录已失效，请重新登录", retryable: false)
        } else if let error = error {
            fail(error.localizedDescription, retryable: true)
        }
    }
}

// MARK: - PeerConnection 代理

final class PcDelegate: NSObject, RTCPeerConnectionDelegate {

    weak var session: RtcSession?
    init(session: RtcSession) { self.session = session }

    func peerConnection(_ peerConnection: RTCPeerConnection,
                        didChange state: RTCIceConnectionState) {
        session?.onIceStateChanged(state)
    }

    func peerConnection(_ peerConnection: RTCPeerConnection,
                        didGenerate candidate: RTCIceCandidate) {
        session?.sendLocalCandidate(candidate)
    }

    func peerConnection(_ peerConnection: RTCPeerConnection,
                        didAdd stream: RTCMediaStream) {
        for track in stream.videoTracks { session?.onTrack(track) }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection,
                        didAdd rtpReceiver: RTCRtpReceiver,
                        streams: [RTCMediaStream]) {
        if let track = rtpReceiver.track { session?.onTrack(track) }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection,
                        didOpen dataChannel: RTCDataChannel) {
        session?.onDataChannel(dataChannel)
    }

    func peerConnection(_ peerConnection: RTCPeerConnection,
                        didChange stateChanged: RTCSignalingState) {}

    func peerConnection(_ peerConnection: RTCPeerConnection,
                        didChange newState: RTCIceGatheringState) {}

    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
}

// MARK: - DataChannel 代理

extension RtcSession: RTCDataChannelDelegate {
    func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {
        if dataChannel.label == "input-channel" {
            delegate?.onInputReady(dataChannel.readyState == .open)
        }
    }

    func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        // 剪贴板/文件/终端响应（MVP 可忽略）
    }
}

// MARK: - 通知名

extension Notification.Name {
    static let cloudPhoneVideoTrack = Notification.Name("cloudPhoneVideoTrack")
    static let cloudPhoneIceCandidate = Notification.Name("cloudPhoneIceCandidate")
}
