import Foundation

/// Inflates a flat sticker into a puffy "balloon" (boards 7.4e: any sticker can go on the shot in 3D). The sticker's
/// alpha, on a small grid, becomes a heightfield from its distance to the outline: round at the edge, gently domed in
/// the middle, with a flatter back. Front and back meet at the outline, so the object is closed and its sides are
/// soft. Platform-neutral; the app turns it into SceneKit geometry with the art on the front.
public struct PuffyMesh: Sendable, Equatable {
    /// x, y, z per vertex. x and y span -1...1 across the longer side (y up); z is towards the viewer.
    public var positions: [Float]
    public var normals: [Float]
    /// u, v per vertex in image space (0,0 top-left), for the sticker texture.
    public var uvs: [Float]
    /// Triangles facing the viewer (indices into the first half of the vertices) and the back (second half).
    public var front: [UInt32]
    public var back: [UInt32]
    public let width: Int
    public let height: Int

    public var vertexCount: Int { positions.count / 3 }

    /// Height of the front surface at a grid point (row, column).
    public func frontHeight(row: Int, column: Int) -> Float { positions[(row * width + column) * 3 + 2] }
    /// Depth of the back surface at a grid point (positive, behind the sticker).
    public func backDepth(row: Int, column: Int) -> Float { -positions[(width * height + row * width + column) * 3 + 2] }

    /// - Parameters:
    ///   - alpha: one byte per grid point, row by row from the top.
    ///   - depth: front bulge as a fraction of the half-width.
    ///   - backShare: how deep the back is compared with the front.
    public static func inflate(alpha: [UInt8], width: Int, height: Int, depth: Double = 0.24, backShare: Double = 0.55,
                               threshold: UInt8 = 110) -> PuffyMesh? {
        guard width > 2, height > 2, alpha.count == width * height else { return nil }
        let count = width * height
        let inside = alpha.map { $0 > threshold }
        guard inside.contains(true) else { return nil }

        // Chamfer (3-4) distance to the nearest outside point; outside the grid counts as outside.
        let big = Double.greatestFiniteMagnitude / 4
        var d = inside.map { $0 ? big : 0 }
        func at(_ r: Int, _ c: Int) -> Double { (r < 0 || c < 0 || r >= height || c >= width) ? 0 : d[r * width + c] }
        for r in 0..<height {
            for c in 0..<width where inside[r * width + c] {
                let best = min(d[r * width + c], at(r, c - 1) + 1, at(r - 1, c) + 1,
                               at(r - 1, c - 1) + 4.0 / 3, at(r - 1, c + 1) + 4.0 / 3)
                d[r * width + c] = best
            }
        }
        for r in stride(from: height - 1, through: 0, by: -1) {
            for c in stride(from: width - 1, through: 0, by: -1) where inside[r * width + c] {
                let best = min(d[r * width + c], at(r, c + 1) + 1, at(r + 1, c) + 1,
                               at(r + 1, c + 1) + 4.0 / 3, at(r + 1, c - 1) + 4.0 / 3)
                d[r * width + c] = best
            }
        }
        // Distance to the outline itself (half a cell in from the first inside point).
        let dist = (0..<count).map { inside[$0] ? max(0, d[$0] - 0.5) : 0 }
        let deepest = max(0.5, dist.max() ?? 0.5)
        let side = Double(max(width, height))
        let radius = max(1.5, min(deepest, side * 0.14))

        // Round profile near the edge plus a soft dome over the whole sticker.
        var h = dist.map { value -> Double in
            guard value > 0 else { return 0 }
            let t = min(1, value / radius)
            let edge = (1 - (1 - t) * (1 - t)).squareRoot()
            let dome = (value / deepest).squareRoot()
            return 0.72 * edge + 0.28 * dome
        }
        // One light blur takes the chamfer facets out; the outside stays flat.
        var smooth = h
        for r in 0..<height {
            for c in 0..<width where inside[r * width + c] {
                var sum = 0.0, n = 0.0
                for dr in -1...1 { for dc in -1...1 {
                    let rr = r + dr, cc = c + dc
                    guard rr >= 0, cc >= 0, rr < height, cc < width else { n += 1; continue }
                    sum += h[rr * width + cc]; n += 1
                } }
                smooth[r * width + c] = sum / n
            }
        }
        h = smooth

        let cell = 2 / side          // world size of one grid step
        let scale = depth            // front height in world units at h = 1
        var positions = [Float](repeating: 0, count: count * 6)
        var normals = [Float](repeating: 0, count: count * 6)
        var uvs = [Float](repeating: 0, count: count * 4)
        func lift(_ r: Int, _ c: Int) -> Double {
            (r < 0 || c < 0 || r >= height || c >= width) ? 0 : h[r * width + c] * scale
        }
        for r in 0..<height {
            for c in 0..<width {
                let i = r * width + c
                let x = (Double(c) + 0.5 - Double(width) / 2) * cell
                let y = -(Double(r) + 0.5 - Double(height) / 2) * cell
                let zf = lift(r, c)
                let zb = zf * backShare
                // Gradient in world space (y up, so the row direction flips).
                let gx = (lift(r, c + 1) - lift(r, c - 1)) / (2 * cell)
                let gy = -(lift(r + 1, c) - lift(r - 1, c)) / (2 * cell)
                let nf = normalised(-gx, -gy, 1)
                let nb = normalised(-gx * backShare, -gy * backShare, -1)
                let u = (Double(c) + 0.5) / Double(width), v = (Double(r) + 0.5) / Double(height)
                for (k, value) in [x, y, zf].enumerated() { positions[i * 3 + k] = Float(value) }
                for (k, value) in [x, y, -zb].enumerated() { positions[(count + i) * 3 + k] = Float(value) }
                for (k, value) in nf.enumerated() { normals[i * 3 + k] = Float(value) }
                for (k, value) in nb.enumerated() { normals[(count + i) * 3 + k] = Float(value) }
                uvs[i * 2] = Float(u); uvs[i * 2 + 1] = Float(v)
                uvs[(count + i) * 2] = Float(u); uvs[(count + i) * 2 + 1] = Float(v)
            }
        }

        // A quad joins four neighbouring grid points when any of them is inside the sticker.
        var front: [UInt32] = [], back: [UInt32] = []
        for r in 0..<(height - 1) {
            for c in 0..<(width - 1) {
                let a = r * width + c, b = a + 1, e = a + width, f = e + 1
                guard inside[a] || inside[b] || inside[e] || inside[f] else { continue }
                // Counter-clockwise seen from the front (+z), clockwise for the back.
                front += [a, e, b, b, e, f].map { UInt32($0) }
                back += [a, b, e, b, f, e].map { UInt32(count + $0) }
            }
        }
        return PuffyMesh(positions: positions, normals: normals, uvs: uvs, front: front, back: back, width: width, height: height)
    }

    private static func normalised(_ x: Double, _ y: Double, _ z: Double) -> [Double] {
        let length = (x * x + y * y + z * z).squareRoot()
        return length > 0 ? [x / length, y / length, z / length] : [0, 0, z < 0 ? -1 : 1]
    }
}
