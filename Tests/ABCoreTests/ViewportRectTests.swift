import ABCore
import Testing

@Suite struct ViewportRectTests {
    private let box = ViewportRect(x: 2, y: 3, width: 14, height: 11)

    @Test func paddingAndClippingUseViewportEdges() throws {
        #expect(box.maxX == 16 && box.maxY == 14 && box.area == 154)
        let padded = box.padded(by: 4)
        #expect(padded == ViewportRect(x: -2, y: -1, width: 22, height: 19))
        #expect(padded.clamped(toWidth: 19, height: 17) == ViewportRect(x: 0, y: 0, width: 19, height: 17))
        #expect(box.clamped(toWidth: 2, height: 12) == nil)
        #expect(box.clamped(toWidth: 30, height: 1) == nil)
        #expect(box.clamped(toWidth: .infinity, height: 50) == nil)
        #expect(try JSONCoding.decode(ViewportRect.self, from: JSONCoding.encode(box)) == box)
    }

    @Test func unionIgnoresInvalidBoxes() {
        let empty = ViewportRect(x: 0, y: 0, width: -2, height: 9)
        let invalid = ViewportRect(x: .nan, y: 0, width: 4, height: 3)
        #expect(empty.area == 0 && !empty.isValid)
        #expect(invalid.clamped(toWidth: 10, height: 10) == nil)
        #expect(ViewportRect.union([]) == nil)
        #expect(ViewportRect.union([invalid, empty]) == nil)
        let other = ViewportRect(x: -4, y: 20, width: 6, height: 3)
        #expect(ViewportRect.union([invalid, box, empty, other]) == ViewportRect(x: -4, y: 3, width: 20, height: 20))
    }
}
