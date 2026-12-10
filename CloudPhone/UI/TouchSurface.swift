import SwiftUI
import UIKit

/// 触控捕获层：把 UITouch 转成视频帧坐标发到 input-channel
struct TouchSurface: UIViewRepresentable {
    let frameSize: CGSize      // 视频帧像素尺寸 (w,h)
    let onTouch: (Int, TouchAction, Int, Int, Int, Int) -> Void

    func makeUIView(context: Context) -> UIView {
        let view = TouchUIView()
        view.isMultipleTouchEnabled = true
        view.backgroundColor = .clear
        view.onTouch = onTouch
        view.frameSizeProvider = { frameSize }
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        if let v = uiView as? TouchUIView {
            v.onTouch = onTouch
            v.frameSizeProvider = { frameSize }
        }
    }
}

final class TouchUIView: UIView {
    var onTouch: ((Int, TouchAction, Int, Int, Int, Int) -> Void)?
    var frameSizeProvider: (() -> CGSize)?

    private var touchIds: [UITouch: Int] = [:]
    private var nextId = 0

    private func id(for touch: UITouch) -> Int {
        if let existing = touchIds[touch] { return existing }
        let id = nextId
        nextId = (nextId + 1) % 8
        touchIds[touch] = id
        return id
    }

    private func convert(_ touch: UITouch, action: TouchAction) {
        guard let size = frameSizeProvider?(), size.width > 0, size.height > 0 else { return }
        let p = touch.location(in: self)
        let boundsW = max(bounds.width, 1)
        let boundsH = max(bounds.height, 1)
        let x = Int((p.x / boundsW) * size.width)
        let y = Int((p.y / boundsH) * size.height)
        onTouch?(id(for: touch), action, x, y, Int(size.width), Int(size.height))
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        touches.forEach { convert($0, action: .down) }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        touches.forEach { convert($0, action: .move) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        touches.forEach {
            convert($0, action: .up)
            touchIds.removeValue(forKey: $0)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        touches.forEach {
            convert($0, action: .cancel)
            touchIds.removeValue(forKey: $0)
        }
    }
}
