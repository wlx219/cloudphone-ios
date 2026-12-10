import SwiftUI
import WebRTC

/// Metal 视频渲染视图。首帧到达时回调 onFirstFrame。
struct VideoView: UIViewRepresentable {
    let track: RTCVideoTrack
    let onFirstFrame: (() -> Void)?
    let onSize: ((Int, Int) -> Void)?

    func makeUIView(context: Context) -> RTCMTLVideoView {
        let videoView = RTCMTLVideoView(frame: .zero)
        videoView.videoContentMode = .scaleAspectFit
        videoView.backgroundColor = .black
        let renderer = FirstFrameRenderer(view: videoView,
                                          onFirstFrame: onFirstFrame,
                                          onSize: onSize)
        context.coordinator.renderer = renderer
        context.coordinator.track = track
        track.add(renderer)
        return videoView
    }

    func updateUIView(_ uiView: RTCMTLVideoView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator() }

    static func dismantleUIView(_ uiView: RTCMTLVideoView, coordinator: Coordinator) {
        if let renderer = coordinator.renderer, let track = coordinator.track {
            track.remove(renderer)
        }
    }

    final class Coordinator {
        var renderer: FirstFrameRenderer?
        var track: RTCVideoTrack?
    }
}

/// 包装 RTCMTLVideoView，转发首帧事件
final class FirstFrameRenderer: NSObject, RTCVideoRenderer {
    weak var view: RTCMTLVideoView?
    let onFirstFrame: (() -> Void)?
    let onSize: ((Int, Int) -> Void)?
    private var firstFrameSent = false

    init(view: RTCMTLVideoView,
         onFirstFrame: (() -> Void)?,
         onSize: ((Int, Int) -> Void)?) {
        self.view = view
        self.onFirstFrame = onFirstFrame
        self.onSize = onSize
    }

    func setSize(_ size: CGSize) {
        view?.setSize(size)
    }

    func renderFrame(_ frame: RTCVideoFrame?) {
        view?.renderFrame(frame)
        guard let frame = frame else { return }
        // GoogleWebRTC 的 RTCVideoFrame 只有 width/height/rotation，
        // 90/270 度旋转时宽高需互换，再回传给触控层用于坐标换算
        let swapped = (frame.rotation.rawValue == 90 || frame.rotation.rawValue == 270)
        let w = Int(swapped ? frame.height : frame.width)
        let h = Int(swapped ? frame.width : frame.height)
        if w > 0 && h > 0 { onSize?(w, h) }
        if !firstFrameSent {
            firstFrameSent = true
            onFirstFrame?()
        }
    }
}
