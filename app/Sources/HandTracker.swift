import CoreVideo
import Foundation
import Vision

/// Finds hand points in an image, on this Mac. Asks Vision for hands only: no face detection.
final class HandTracker {
    static let minimumConfidence: Float = 0.3
    private let request: VNDetectHumanHandPoseRequest = {
        let r = VNDetectHumanHandPoseRequest()
        r.maximumHandCount = 2
        return r
    }()

    func track(_ image: CVPixelBuffer, time: TimeInterval) throws -> TrackedFrame {
        let started = DispatchTime.now().uptimeNanoseconds
        try VNImageRequestHandler(cvPixelBuffer: image, orientation: .up).perform([request])
        let hands: [Hand] = try (request.results ?? []).map { observation in
            Hand(points: try observation.recognizedPoints(.all)
                .filter { $0.value.confidence >= Self.minimumConfidence }
                .mapValues(\.location))
        }
        let ms = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000
        let aspect = CGFloat(CVPixelBufferGetWidth(image)) / CGFloat(CVPixelBufferGetHeight(image))
        return TrackedFrame(time: time, hands: hands, aspect: aspect, processingMs: ms)
    }
}
