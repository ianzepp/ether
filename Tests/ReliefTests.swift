import Metal
import XCTest
import simd

@testable import Ether

final class ReliefTests: XCTestCase {
    func testTerrainKernel() throws {
        let terrain = try Relief()
        let vertices = terrain.mesh.contents().assumingMemoryBound(to: Point4.self)
        XCTAssertEqual(terrain.hills.count, 1536 * 1024)
        XCTAssertEqual(terrain.sites.count, 23)
        XCTAssertEqual(Set(terrain.sites.map(\.id)).count, terrain.sites.count)
        for station in terrain.sites {
            let p = terrain.point(station.lat, station.lon)
            XCTAssertLessThan(abs(p.x), 80)
            XCTAssertLessThan(abs(p.y), 53.34)
        }
        let heights = terrain.hills
        let w = Relief.width
        var maxError: Float = 0
        for i in stride(from: w + 1, to: heights.count - w - 1, by: 13) where i % w > 0 && i % w < w - 1 {
            let dx = Float(heights[i - 1] - heights[i + 1]) * 0.0192
            let dy = Float(heights[i + w] - heights[i - w]) * 0.0192
            let z = Float(heights[i]) * 0.004
            let expected = Point4(normalize(Point3(dx, dy, 1)), z)
            maxError = max(maxError, simd_abs(vertices[i] - expected).max())
        }
        XCTAssertLessThan(maxError, 0.00001)
        print("Faber relief GPU absolute error", maxError)
        // Draw actual terrain twice, comparing the two projections.
        let color = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: 560, height: 360, mipmapped: false)
        color.storageMode = .shared
        color.usage = .renderTarget
        let texture = try XCTUnwrap(terrain.device.makeTexture(descriptor: color))
        let depth = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .depth32Float, width: 560, height: 360, mipmapped: false)
        depth.usage = .renderTarget
        depth.storageMode = .private
        let d = try XCTUnwrap(terrain.device.makeTexture(descriptor: depth))
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.depthAttachment.texture = d
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        func render(_ c: MapCamera) throws -> Data {
            let command = try XCTUnwrap(terrain.queue.makeCommandBuffer())
            terrain.draw(
                try XCTUnwrap(command.makeRenderCommandEncoder(descriptor: pass)), c,
                CGSize(width: 560, height: 360))
            command.commit()
            command.waitUntilCompleted()
            XCTAssertNil(command.error)
            var bytes = Data(count: 560 * 360 * 4)
            bytes.withUnsafeMutableBytes { ptr in
                if let p = ptr.baseAddress {
                    texture.getBytes(
                        p, bytesPerRow: 560 * 4, from: MTLRegionMake2D(0, 0, 560, 360), mipmapLevel: 0)
                }
            }
            return bytes
        }
        let home = try render(MapCamera())
        let rotated = try render(MapCamera(yaw: 0.7, elevation: 1.1))
        XCTAssertNotEqual(home, rotated)
    }
    func testChannelMatching() throws {
        let sites = try JSONDecoder().decode([Station].self, from: Asset.data("Sites.json"))
        let xml = """
            <ScannerInfo Mode="Scan Mode"><System Name="Buncombe"/><ConvFrequency Freq="224.6000MHz" Name="Spivey Mtn."/><Property Mute="Unmute" Rssi="-107"/></ScannerInfo>
            """
        let f = try Frame.parse(xml: xml)
        XCTAssertEqual(sites.filter { $0.matches(f) }.map(\.name), ["Spivey Mtn"])
        let wrong = try Frame.parse(xml: xml.replacingOccurrences(of: "224.6000", with: "224.9800"))
        XCTAssertFalse(sites.contains { $0.matches(wrong) })
    }
}
