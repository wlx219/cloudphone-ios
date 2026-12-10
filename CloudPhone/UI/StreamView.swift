import SwiftUI
import GoogleWebRTC

struct StreamView: View {
    let device: Device
    @EnvironmentObject var store: SessionStore
    @Environment(\.dismiss) var dismiss

    @StateObject private var vm = StreamViewModel()
    @State private var videoTrack: RTCVideoTrack?

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                if let track = videoTrack {
                    VideoView(
                        track: track,
                        onFirstFrame: {
                            Task { @MainActor in vm.session?.markFirstFrame() }
                        },
                        onSize: { w, h in
                            Task { @MainActor in vm.onVideoSize(width: w, height: h) }
                        }
                    )
                    .ignoresSafeArea()
                    TouchSurface(frameSize: vm.frameSize) { pid, action, x, y, w, h in
                        vm.session?.input.touch(pointerId: pid, action: action, x: x, y: y, w: w, h: h)
                    }
                    .ignoresSafeArea()
                } else {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text(vm.statusText).foregroundColor(.secondary).font(.caption)
                    }
                }

                if let error = vm.error {
                    VStack {
                        Spacer()
                        Text(error).foregroundColor(.white).font(.caption)
                            .padding().background(.black.opacity(0.7)).cornerRadius(8)
                        Button("重试") { videoTrack = nil; vm.reconnect() }
                            .buttonStyle(.borderedProminent)
                        Spacer()
                    }
                }

                // 悬浮控制栏
                VStack {
                    Spacer()
                    HStack(spacing: 20) {
                        ControlButton(icon: "house.fill") { vm.pressHome() }
                        ControlButton(icon: "arrow.left") { vm.pressBack() }
                        ControlButton(icon: "square.stack.fill") { vm.pressRecents() }
                        ControlButton(icon: "power") { vm.pressPower() }
                        ControlButton(icon: "keyboard") { vm.showTextInput = true }
                    }
                    .padding(12)
                    .background(.black.opacity(0.6))
                    .cornerRadius(16)
                    .padding(.bottom, 20)
                }
            }
            .navigationTitle(device.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") { vm.disconnect(); dismiss() }
                }
            }
            .onAppear {
                vm.start(device: device, endpoint: store.endpoint, token: store.token)
            }
            .onReceive(NotificationCenter.default.publisher(for: .cloudPhoneVideoTrack)) { note in
                if let track = note.object as? RTCVideoTrack {
                    videoTrack = track
                }
            }
            .alert("输入文本", isPresented: $vm.showTextInput) {
                TextField("文本", text: $vm.inputText)
                Button("取消", role: .cancel) {}
                Button("发送") { vm.sendText() }
            }
        }
    }
}

struct ControlButton: View {
    let icon: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundColor(.white)
                .frame(width: 44, height: 44)
                .background(Color.white.opacity(0.15))
                .cornerRadius(10)
        }
    }
}

// MARK: - ViewModel

@MainActor
final class StreamViewModel: ObservableObject {
    @Published var statusText = "连接中..."
    @Published var error: String?
    @Published var frameSize = CGSize(width: 720, height: 1280)
    @Published var showTextInput = false
    @Published var inputText = ""

    private(set) var session: RtcSession?
    private var device: Device?
    private var endpoint: ServerEndpoint?
    private var token: String?

    func start(device: Device, endpoint: ServerEndpoint?, token: String?) {
        self.device = device
        self.endpoint = endpoint
        self.token = token
        connect()
    }

    func reconnect() {
        error = nil
        session?.close()
        connect()
    }

    private func connect() {
        guard let device = device, let endpoint = endpoint else {
            error = "服务器地址无效"
            return
        }
        statusText = "连接中..."
        let s = RtcSession(endpoint: endpoint,
                           deviceId: device.id,
                           authToken: token,
                           shareToken: nil,
                           sharePwd: nil,
                           delegate: self)
        self.session = s
        s.start()
    }

    func disconnect() { session?.close() }

    func onVideoSize(width: Int, height: Int) {
        frameSize = CGSize(width: width, height: height)
    }

    func pressHome() { _ = session?.input.press(AndroidKey.HOME) }
    func pressBack() { _ = session?.input.press(AndroidKey.BACK) }
    func pressRecents() { _ = session?.input.press(AndroidKey.APP_SWITCH) }
    func pressPower() { _ = session?.input.press(AndroidKey.POWER) }
    func sendText() {
        _ = session?.input.text(inputText)
        inputText = ""
    }
}

extension StreamViewModel: RtcSessionDelegate {
    nonisolated func onPhase(_ phase: ConnectionPhase) {
        Task { @MainActor in
            switch phase {
            case .signaling: statusText = "连接信令服务器..."
            case .waitingOffer: statusText = "等待设备响应..."
            case .negotiating: statusText = "建立连接中..."
            case .connected: statusText = "已连接"; error = nil
            case .interrupted: statusText = "网络中断，尝试恢复..."
            case .failed(let msg, _): error = msg
            case .closed: statusText = "已断开"
            }
        }
    }

    nonisolated func onVideoSize(width: Int, height: Int) {
        Task { @MainActor in
            frameSize = CGSize(width: width, height: height)
        }
    }

    nonisolated func onInputReady(_ ready: Bool) {
        // 可据此启用/禁用控制栏
    }

    nonisolated func onError(_ message: String) {
        Task { @MainActor in error = message }
    }
}
