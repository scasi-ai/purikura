import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// Spatial photos (boards §7.3 "Camera features" and "Animated sheet"): the wide and ultra-wide back lenses sit side
/// by side when the phone is held sideways, so one press gives a stereo pair. The ultra-wide is cropped to the wide
/// lens's field of view and both are written as a stereo-pair HEIC that opens in 3D on Apple Vision Pro.
enum SpatialPhoto {
    /// - Parameters:
    ///   - wide, ultraWide: the two constituent photos of one capture.
    ///   - wideFOV, ultraWideFOV: each lens's horizontal field of view in degrees.
    ///   - wideIsLeft: which lens is the left eye for the way the phone was held.
    ///   - baseline: distance between the lenses in metres.
    static func make(wide: Data, ultraWide: Data, wideFOV: Float, ultraWideFOV: Float, wideIsLeft: Bool,
                     baseline: Double = 0.0192) -> Data? {
        guard let main = CIImage(data: wide, options: [.applyOrientationProperty: true]),
              let other = CIImage(data: ultraWide, options: [.applyOrientationProperty: true]),
              wideFOV > 0, ultraWideFOV > wideFOV else { return nil }
        let size = main.extent.size
        // The share of the ultra-wide frame that the wide lens sees.
        let ratio = CGFloat(tan(Double(wideFOV) * .pi / 360) / tan(Double(ultraWideFOV) * .pi / 360))
        let crop = CGRect(x: other.extent.midX - other.extent.width * ratio / 2, y: other.extent.midY - other.extent.height * ratio / 2,
                          width: other.extent.width * ratio, height: other.extent.height * ratio)
        let matched = other.cropped(to: crop)
            .transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
            .transformed(by: CGAffineTransform(scaleX: size.width / crop.width, y: size.height / crop.height))
        let wideUp = main.transformed(by: CGAffineTransform(translationX: -main.extent.minX, y: -main.extent.minY))
        let rect = CGRect(origin: .zero, size: size)
        guard let wideImage = GPU.context.createCGImage(wideUp, from: rect),
              let ultraImage = GPU.context.createCGImage(matched, from: rect) else { return nil }

        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.heic.identifier as CFString, 2, nil) else { return nil }
        let focal = Double(size.width) / 2 / tan(Double(wideFOV) * .pi / 360)
        let intrinsics: [Double] = [focal, 0, Double(size.width) / 2, 0, focal, Double(size.height) / 2, 0, 0, 1]
        func properties(left: Bool) -> CFDictionary {
            let group: [CFString: Any] = [
                kCGImagePropertyGroupIndex: 0,
                kCGImagePropertyGroupType: kCGImagePropertyGroupTypeStereoPair,
                (left ? kCGImagePropertyGroupImageIsLeftImage : kCGImagePropertyGroupImageIsRightImage): true,
                kCGImagePropertyGroupImageDisparityAdjustment: 0,
            ]
            let camera: [CFString: Any] = [
                kIIOMetadata_CameraModelKey: [
                    kIIOCameraModel_Intrinsics: intrinsics,
                    kIIOCameraModel_ModelType: kIIOCameraModelType_SimplifiedPinhole,
                ] as [CFString: Any],
                kIIOMetadata_CameraExtrinsicsKey: [
                    kIIOCameraExtrinsics_Position: [left ? 0 : baseline, 0, 0],
                    kIIOCameraExtrinsics_Rotation: [1.0, 0, 0, 0, 1, 0, 0, 0, 1],
                ] as [CFString: Any],
            ]
            return [
                kCGImagePropertyGroups: group,
                kCGImagePropertyHEIFDictionary: camera,
                kCGImageDestinationLossyCompressionQuality: 0.9,
            ] as [CFString: Any] as CFDictionary
        }
        let (left, right) = wideIsLeft ? (wideImage, ultraImage) : (ultraImage, wideImage)
        CGImageDestinationAddImage(destination, left, properties(left: true))
        CGImageDestinationAddImage(destination, right, properties(left: false))
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}
