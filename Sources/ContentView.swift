import AVFoundation
import SwiftUI

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {}
}

struct ContentView: View {
    @StateObject private var camera = CameraModel()
    @Environment(\.scenePhase) private var scenePhase

    private var aligned: Bool { camera.guidance?.isAligned == true }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if camera.permissionDenied {
                VStack(spacing: 16) {
                    Text("ShotFinder needs your camera.")
                    Link("Open Settings", destination: URL(string: UIApplication.openSettingsURLString)!)
                }
                .foregroundStyle(.white)
            } else {
                VStack(spacing: 16) {
                    Text(camera.message ?? hint)
                        .font(.headline)
                        .foregroundStyle(aligned ? .green : .white)
                        .frame(height: 30)

                    // 3:4 matches the photo, so overlay positions line up exactly.
                    CameraPreview(session: camera.session)
                        .aspectRatio(3.0 / 4.0, contentMode: .fit)
                        .overlay { overlay }
                        .clipped()
                        .gesture(
                            MagnificationGesture()
                                .onChanged { camera.pinchChanged($0) }
                                .onEnded { _ in camera.pinchEnded() }
                        )

                    Spacer(minLength: 0)

                    Button(action: camera.capture) {
                        Circle()
                            .fill(aligned ? Color.green : Color.white)
                            .frame(width: 68, height: 68)
                            .padding(5)
                            .overlay(Circle().stroke(.white, lineWidth: 3))
                    }
                    .accessibilityLabel("Take photo")
                    .padding(.bottom, 8)
                }
            }
        }
        .sensoryFeedback(.success, trigger: aligned) { _, now in now }
        .onAppear { camera.start() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { camera.start() }
            if phase == .background { camera.stop() }
        }
    }

    private var hint: String {
        guard let g = camera.guidance else { return "Point at something" }
        if g.isAligned { return "Hold still. That's the shot." }
        var parts: [String] = []
        if g.pans.contains(.left) { parts.append("turn left") }
        if g.pans.contains(.right) { parts.append("turn right") }
        if g.pans.contains(.up) { parts.append("tilt up") }
        if g.pans.contains(.down) { parts.append("tilt down") }
        if g.zoom == .zoomIn { parts.append("pinch to zoom in") }
        if g.zoom == .zoomOut { parts.append("zoom out") }
        let text = parts.joined(separator: ", ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    @ViewBuilder
    private var overlay: some View {
        GeometryReader { geo in
            if let g = camera.guidance {
                let w = geo.size.width
                let h = geo.size.height
                let color: Color = g.isAligned ? .green : .yellow

                // What it found
                RoundedRectangle(cornerRadius: 10)
                    .stroke(color, lineWidth: 2)
                    .frame(width: g.subject.width * w, height: g.subject.height * h)
                    .position(x: g.subject.midX * w, y: g.subject.midY * h)

                // Where to put it
                Circle()
                    .stroke(color, style: StrokeStyle(lineWidth: 3, dash: [5]))
                    .frame(width: 44, height: 44)
                    .position(x: g.target.x * w, y: g.target.y * h)

                // Which way to turn
                ForEach(g.pans, id: \.self) { pan in
                    arrow(pan)
                        .position(x: pan == .left ? 36 : pan == .right ? w - 36 : w / 2,
                                  y: pan == .up ? 36 : pan == .down ? h - 36 : h / 2)
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func arrow(_ pan: Guidance.Pan) -> some View {
        let name: String
        switch pan {
        case .left: name = "arrow.left"
        case .right: name = "arrow.right"
        case .up: name = "arrow.up"
        case .down: name = "arrow.down"
        }
        return Image(systemName: name)
            .font(.system(size: 34, weight: .bold))
            .foregroundStyle(.white)
            .shadow(radius: 4)
    }
}
