import Foundation
import Testing
@testable import LarkspurSystem

struct RasterTests {
    /// 1 2 3
    /// 4 5 6
    private let small = Raster(width: 3, height: 2) { rows, out in for y in rows { for x in 0..<3 { out[y * 3 + x] = UInt32(y * 3 + x + 1) } } }
    private func numbers(_ r: Raster) -> [UInt32] { Array(UnsafeBufferPointer(start: r.pixels, count: r.width * r.height)) }

    @Test func turns() {
        #expect(numbers(small.turned(.right)) == [4, 1, 5, 2, 6, 3])
        #expect(numbers(small.turned(.left)) == [3, 6, 2, 5, 1, 4])
        #expect(numbers(small.turned(Orientation(2))) == [6, 5, 4, 3, 2, 1])
        #expect(numbers(small.turned(.mirrored)) == [3, 2, 1, 6, 5, 4])
        #expect(numbers(small.turned(.upsideDown)) == [4, 5, 6, 1, 2, 3])
        #expect(small.turned(.right).width == 2)
    }
    @Test func turnsAddUp() {
        let all = (0..<4).flatMap { [Orientation($0), Orientation($0, flipped: true)] }
        for a in all {
            for b in all { #expect(numbers(small.turned(a).turned(b)) == numbers(small.turned(a.then(b)))) }
            #expect(a.then(a.inverse) == .upright)
            #expect(Orientation(code: a.code) == a)
        }
    }
    @Test func turnsLargeOnesTheSameWay() {
        let large = Raster(width: 1000, height: 700) { rows, out in for y in rows { for x in 0..<1000 { out[y * 1000 + x] = UInt32(y * 1000 + x) } } }
        let right = large.turned(.right)
        #expect(right.width == 700 && right.pixels[699] == 0 && right.pixels[999 * 700] == 699_999)
        #expect(numbers(right.turned(.left)) == numbers(large))
    }
    @Test func cutsAndHalves() {
        #expect(small.cropped(x: 1, y: 0, width: 9, height: 2).map(numbers) == [2, 3, 5, 6])
        #expect(small.cropped(x: 3, y: 0, width: 1, height: 1) == nil)
        let four = Raster(width: 2, height: 2) { rows, out in for y in rows { for x in 0..<2 { out[y * 2 + x] = [0xff000000, 0xff0000ff, 0xffff0000, 0xffffff00][y * 2 + x] } } }
        #expect(numbers(four.halved) == [0xff804040])
    }

    // SOI, APP0, and the end of the picture.
    private let jpeg = Data([0xff, 0xd8, 0xff, 0xe0, 0, 4, 1, 2, 0xff, 0xda, 9, 9, 9, 0xff, 0xd9])
    @Test func turnsWithoutTouchingThePicture() throws {
        #expect(PictureNotes.orientation(of: jpeg) == .upright)
        let turned = try #require(PictureNotes.turning(jpeg, to: .right))
        #expect(PictureNotes.orientation(of: turned) == .right)
        #expect(turned.suffix(7) == jpeg.suffix(7) && turned.prefix(8) == jpeg.prefix(8))
        let again = try #require(PictureNotes.turning(turned, to: .upsideDown))
        #expect(PictureNotes.orientation(of: again) == .upsideDown && again.count == turned.count)
    }
    @Test func addsTheLineThatIsMissing() throws {
        // Notes of a little-endian camera: only its name, "Cam".
        let table: [UInt8] = [0x49, 0x49, 42, 0, 8, 0, 0, 0, 1, 0, 0x0f, 0x01, 2, 0, 4, 0, 0, 0, 0x43, 0x61, 0x6d, 0, 0, 0, 0, 0]
        let notes = [0xff, 0xe1, 0, UInt8(table.count + 8)] + Array("Exif\0\0".utf8) + table
        let camera = Data([0xff, 0xd8] + notes + [0xff, 0xda, 9, 9])
        let turned = try #require(PictureNotes.turning(camera, to: .left))
        #expect(PictureNotes.orientation(of: turned) == .left)
        #expect(turned.range(of: Data("Cam".utf8)) != nil)
        let copied = PictureNotes.copying(from: turned, into: jpeg)
        #expect(PictureNotes.orientation(of: copied) == .upright)
        #expect(copied.range(of: Data("Cam".utf8)) != nil && copied.suffix(7) == jpeg.suffix(7))
    }
}
