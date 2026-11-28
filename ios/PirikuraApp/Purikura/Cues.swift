import AVKit
import SwiftUI
import CoreImage
import Vision

/// Hands-free shutter cues, read from preview frames on the camera queue.
enum Cues {
    /// A peace sign: index and middle fingers out, ring and little fingers folded (Vision hand pose).
    static func peace(in frame: CIImage) -> Bool {
        let request = VNDetectHumanHandPoseRequest()
        request.maximumHandCount = 4
        guard (try? VNImageRequestHandler(ciImage: frame).perform([request])) != nil else { return false }
        for hand in request.results ?? [] {
            guard let points = try? hand.recognizedPoints(.all),
                  let wrist = points[.wrist], wrist.confidence > 0.3 else { continue }
            func reach(_ tip: VNHumanHandPoseObservation.JointName) -> CGFloat? {
                guard let p = points[tip], p.confidence > 0.3 else { return nil }
                return hypot(p.location.x - wrist.location.x, p.location.y - wrist.location.y)
            }
            guard let index = reach(.indexTip), let middle = reach(.middleTip),
                  let ring = reach(.ringTip), let little = reach(.littleTip) else { continue }
            let folded = max(ring, little)
            if min(index, middle) > folded * 1.5 { return true }
        }
        return false
    }

    private static let faces = CIDetector(ofType: CIDetectorTypeFace, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyLow])

    /// Anyone smiling (Core Image face features).
    static func smile(in frame: CIImage) -> Bool {
        let found = faces?.features(in: frame, options: [CIDetectorSmile: true]) ?? []
        return found.contains { ($0 as? CIFaceFeature)?.hasSmile == true }
    }
}


/// Physical buttons as the shutter: volume up/down and Camera Control (iOS 18 `onCameraCaptureEvent`).
struct PhysicalShutter: ViewModifier {
    let fire: () -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onCameraCaptureEvent { event in
                if event.phase == .ended { fire() }
            }
        } else {
            content
        }
    }
}
