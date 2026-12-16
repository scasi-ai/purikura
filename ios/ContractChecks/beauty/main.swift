// Checks where Beauty's effects land, in pixels, on the debug fixture portraits. Run with ./run.sh on a Mac: the
// Simulator's Vision puts face landmarks in the wrong place, so this can't be a Simulator test.
import CoreImage
import Foundation

let context = CIContext()
var failures = 0
func check(_ ok: Bool, _ message: String) { if !ok { failures += 1 }; print(ok ? "  ok   " : "  FAIL ", message) }

func pixels(_ image: CIImage) -> [UInt8] {
    let e = image.extent, w = Int(e.width), h = Int(e.height)
    var out = [UInt8](repeating: 0, count: w * h * 4)
    context.render(image, toBitmap: &out, rowBytes: w * 4, bounds: e, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    return out
}

func box(_ points: [CGPoint]) -> CGRect {
    let x = points.map(\.x), y = points.map(\.y)
    return CGRect(x: x.min()!, y: y.min()!, width: x.max()! - x.min()!, height: y.max()! - y.min()!)
}

/// Mean change (0...255) inside each eye, in the rest of the face box, and outside every face.
func change(_ a: [UInt8], _ b: [UInt8], _ extent: CGRect, _ faces: [Beauty.Face]) -> (left: Double, right: Double, face: Double, outside: Double) {
    let lefts = faces.map { box($0.leftEye) }, rights = faces.map { box($0.rightEye) }
    var sum = [0.0, 0, 0, 0], count = [0.0, 0, 0, 0]
    let w = Int(extent.width)
    for i in 0..<(a.count / 4) {
        let p = CGPoint(x: extent.minX + CGFloat(i % w) + 0.5, y: extent.maxY - CGFloat(i / w) - 0.5)
        let area = lefts.contains { $0.contains(p) } ? 0 : rights.contains { $0.contains(p) } ? 1 : faces.contains { $0.boundingBox.contains(p) } ? 2 : 3
        sum[area] += Double((0..<3).map { abs(Int(a[i * 4 + $0]) - Int(b[i * 4 + $0])) }.max()!)
        count[area] += 1
    }
    let mean = (0..<4).map { count[$0] == 0 ? 0 : sum[$0] / count[$0] }
    return (mean[0], mean[1], mean[2], mean[3])
}

func only(_ path: WritableKeyPath<BeautySettings, Double?>, _ value: Double) -> BeautySettings {
    var settings = BeautySettings(level: .off, autoEnhance: false)
    settings[keyPath: path] = value
    return settings
}

let sliders: [(String, WritableKeyPath<BeautySettings, Double?>)] = [("Skin", \.skin), ("Eyes", \.eyes), ("Face shape", \.faceShape)]
var withFace = 0
for path in CommandLine.arguments.dropFirst() {
    let photo = CIImage(contentsOf: URL(fileURLWithPath: path), options: [.applyOrientationProperty: true])!
    let k = 720 / max(photo.extent.width, photo.extent.height)
    let scaled = photo.transformed(by: CGAffineTransform(scaleX: k, y: k))
    let variants = [
        ("export", photo),
        ("preview size", scaled.cropped(to: scaled.extent.insetBy(dx: 1, dy: 1).integral)),
        ("mirrored", photo.transformed(by: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: photo.extent.width, ty: 0))),
    ]
    for (name, image) in variants {
        let faces = Beauty.faces(in: image), before = pixels(image)
        print("\(URL(fileURLWithPath: path).lastPathComponent), \(name): \(faces.count) face(s)")
        if !faces.isEmpty { withFace += 1 }
        for (slider, key) in sliders {
            func run(_ value: Double, _ faces: [Beauty.Face]) -> (left: Double, right: Double, face: Double, outside: Double) {
                change(before, pixels(Beauty.apply(image, only(key, value), faces: faces)), image.extent, faces)
            }
            let zero = run(0, faces), none = run(1, [])
            check(zero.left + zero.right + zero.face + zero.outside < 0.1, "\(slider) at zero leaves the photo alone")
            check(none.outside < 0.1, "\(slider) without a face leaves the photo alone")
            guard !faces.isEmpty else { continue }
            let half = run(0.5, faces), high = run(1, faces)
            let values = String(format: "left eye %.1f, right eye %.1f, face %.1f, outside %.2f", high.left, high.right, high.face, high.outside)
            check(high.outside < 0.2, "\(slider) stays inside the face (\(values))")
            if slider == "Eyes" {
                check(high.left > 5 && high.right > 5, "Eyes changes both eyes (\(values))")
                check(half.left > 2 && half.right > 2 && half.left < high.left && half.right < high.right, "Eyes grows with the slider")
            } else {
                check(high.face > 1 && half.face > 0.3 && half.face < high.face, "\(slider) changes the face and grows with the slider (\(values))")
                check(high.left < 1 && high.right < 1, "\(slider) leaves the eyes alone (\(values))")
            }
        }
    }
}
check(withFace > 0, "at least one fixture has a detectable face")
print(failures == 0 ? "PASSED" : "FAILED: \(failures)")
exit(failures == 0 ? 0 : 1)
