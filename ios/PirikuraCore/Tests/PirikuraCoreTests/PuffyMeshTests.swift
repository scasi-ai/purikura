import Foundation
import Testing
@testable import PirikuraCore

/// A filled disc on a square grid, like a round sticker's alpha.
private func disc(_ side: Int, radius: Double) -> [UInt8] {
    (0..<side * side).map { i in
        let r = Double(i / side) + 0.5 - Double(side) / 2, c = Double(i % side) + 0.5 - Double(side) / 2
        return (r * r + c * c).squareRoot() <= radius ? 255 : 0
    }
}

@Test func nothingToInflateGivesNoMesh() {
    #expect(PuffyMesh.inflate(alpha: [UInt8](repeating: 0, count: 64), width: 8, height: 8) == nil)
    #expect(PuffyMesh.inflate(alpha: [255, 255], width: 2, height: 1) == nil)
}

@Test func aDiscPuffsUpInTheMiddleAndMeetsItsBackAtTheEdge() throws {
    let mesh = try #require(PuffyMesh.inflate(alpha: disc(40, radius: 16), width: 40, height: 40))
    let middle = mesh.frontHeight(row: 20, column: 20)
    let nearEdge = mesh.frontHeight(row: 20, column: 5)
    #expect(middle > nearEdge && nearEdge > 0)
    // Outside the outline front and back are the same point, so the balloon is closed.
    #expect(mesh.frontHeight(row: 0, column: 0) == 0 && mesh.backDepth(row: 0, column: 0) == 0)
    // The back is flatter than the front.
    #expect(mesh.backDepth(row: 20, column: 20) < middle && mesh.backDepth(row: 20, column: 20) > 0)
    // Symmetric left and right.
    #expect(abs(mesh.frontHeight(row: 20, column: 10) - mesh.frontHeight(row: 20, column: 29)) < 1e-4)
}

@Test func theMeshIsWellFormed() throws {
    let mesh = try #require(PuffyMesh.inflate(alpha: disc(32, radius: 12), width: 32, height: 32))
    #expect(mesh.vertexCount == 32 * 32 * 2)
    #expect(mesh.normals.count == mesh.positions.count && mesh.uvs.count == mesh.vertexCount * 2)
    #expect(!mesh.front.isEmpty && mesh.front.count == mesh.back.count && mesh.front.count.isMultiple(of: 3))
    #expect(mesh.front.allSatisfy { Int($0) < mesh.vertexCount / 2 })
    #expect(mesh.back.allSatisfy { Int($0) >= mesh.vertexCount / 2 && Int($0) < mesh.vertexCount })
    #expect(mesh.positions.allSatisfy { $0.isFinite && abs($0) <= 1.01 })
    // The middle faces the viewer on the front and away on the back.
    let centre = 16 * 32 + 16
    #expect(mesh.normals[centre * 3 + 2] > 0.95)
    #expect(mesh.normals[(32 * 32 + centre) * 3 + 2] < -0.95)
}

@Test func frontTrianglesFaceTheViewer() throws {
    let mesh = try #require(PuffyMesh.inflate(alpha: disc(24, radius: 9), width: 24, height: 24))
    func z(_ t: ArraySlice<UInt32>) -> Float {
        let p = t.map { Int($0) * 3 }
        let ax = mesh.positions[p[1]] - mesh.positions[p[0]], ay = mesh.positions[p[1] + 1] - mesh.positions[p[0] + 1]
        let bx = mesh.positions[p[2]] - mesh.positions[p[0]], by = mesh.positions[p[2] + 1] - mesh.positions[p[0] + 1]
        return ax * by - ay * bx
    }
    #expect(z(mesh.front[0..<3]) > 0)
    #expect(z(mesh.back[0..<3]) < 0)
}

@Test func wideStickersKeepTheirShape() throws {
    var alpha = [UInt8](repeating: 0, count: 40 * 20)
    for r in 4..<16 { for c in 4..<36 { alpha[r * 40 + c] = 255 } }
    let mesh = try #require(PuffyMesh.inflate(alpha: alpha, width: 40, height: 20))
    let xs = stride(from: 0, to: mesh.positions.count / 2, by: 3).map { mesh.positions[$0] }
    let ys = stride(from: 1, to: mesh.positions.count / 2, by: 3).map { mesh.positions[$0] }
    #expect((xs.max() ?? 0) > 0.95 && (ys.max() ?? 0) < 0.55)
}
