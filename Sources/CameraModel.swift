import AVFoundation
import Combine
import Photos
import Vision

final class CameraModel: NSObject, ObservableObject {
    @Published var guidance: Guidance?
    @Published var message: String?
    @Published var permissionDenied = false

    let session = AVCaptureSession()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let photoOutput = AVCapturePhotoOutput()
    private let sessionQueue = DispatchQueue(label: "camera.session")
    private let visionQueue = DispatchQueue(label: "camera.vision")

    private var device: AVCaptureDevice?
    private var configured = false
    private var zoomAtPinchStart: CGFloat?

    // Only touched on visionQueue.
    private var composer = Composer()
    private var lastAnalysis = Date.distantPast
    private var misses = 0

    func start() {
        AVCaptureDevice.requestAccess(for: .video) { granted in
            guard granted else {
                DispatchQueue.main.async { self.permissionDenied = true }
                return
            }
            self.sessionQueue.async {
                if !self.configured { self.configure() }
                if !self.session.isRunning { self.session.startRunning() }
            }
        }
    }

    func stop() {
        sessionQueue.async { self.session.stopRunning() }
    }

    private func configure() {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .photo

        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: camera),
              session.canAddInput(input),
              session.canAddOutput(videoOutput),
              session.canAddOutput(photoOutput) else {
            show("Couldn't start the camera")
            return
        }
        session.addInput(input)
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.setSampleBufferDelegate(self, queue: visionQueue)
        session.addOutput(videoOutput)
        session.addOutput(photoOutput)

        // Portrait frames, so Vision sees what you see.
        for output in [videoOutput, photoOutput] as [AVCaptureOutput] {
            if let connection = output.connection(with: .video),
               connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }
        }
        device = camera
        configured = true
    }

    // MARK: Zoom

    func pinchChanged(_ scale: CGFloat) {
        sessionQueue.async {
            guard let device = self.device else { return }
            let base = self.zoomAtPinchStart ?? device.videoZoomFactor
            self.zoomAtPinchStart = base
            let zoom = min(max(base * scale, 1), min(5, device.activeFormat.videoMaxZoomFactor))
            if (try? device.lockForConfiguration()) != nil {
                device.videoZoomFactor = zoom
                device.unlockForConfiguration()
            }
        }
    }

    func pinchEnded() {
        sessionQueue.async { self.zoomAtPinchStart = nil }
    }

    // MARK: Photo

    func capture() {
        sessionQueue.async {
            guard self.configured, self.session.isRunning else { return }
            self.photoOutput.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
        }
    }

    private func show(_ text: String) {
        DispatchQueue.main.async {
            self.message = text
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                if self.message == text { self.message = nil }
            }
        }
    }
}

// MARK: - Finding the subject

extension CameraModel: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput,
                       didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard Date().timeIntervalSince(lastAnalysis) > 0.12,
              let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastAnalysis = Date()

        let request = VNGenerateObjectnessBasedSaliencyImageRequest()
        try? VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up).perform([request])
        let objects = request.results?.first?.salientObjects ?? []

        // Prefer objects that are both confident and reasonably large.
        let best = objects.max { score($0) < score($1) }

        guard let found = best else {
            misses += 1
            if misses > 4 {
                composer.reset()
                DispatchQueue.main.async { self.guidance = nil }
            }
            return
        }
        misses = 0

        // Vision measures from the bottom-left; the screen measures from the top-left.
        let b = found.boundingBox
        let rect = CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height)

        let zoom = device?.videoZoomFactor ?? 1
        let result = composer.update(with: rect, canZoomIn: zoom < 4.9, canZoomOut: zoom > 1.05)
        DispatchQueue.main.async { self.guidance = result }
    }

    private func score(_ object: VNRectangleObservation) -> CGFloat {
        CGFloat(object.confidence) * (object.boundingBox.width * object.boundingBox.height).squareRoot()
    }
}

// MARK: - Saving

extension CameraModel: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishProcessingPhoto photo: AVCapturePhoto,
                     error: Error?) {
        guard error == nil, let data = photo.fileDataRepresentation() else {
            show("Couldn't take the photo")
            return
        }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                self.show("Allow Photos access in Settings")
                return
            }
            PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
            } completionHandler: { saved, _ in
                self.show(saved ? "Saved to Photos" : "Couldn't save the photo")
            }
        }
    }
}
