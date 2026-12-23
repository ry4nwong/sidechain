import CoreGraphics
import Foundation

// The tidy stage: what the Stage panel draws. Not to scale and not the room: the lights stand in one
// row in their order from left to right, every laser throws its light straight up, and a rope is a
// glowing line along the floor under all of it.

extension StageLayout {
    /// Share of the stage width left free at each end of the rope line, and between two ropes on it.
    static let ropeMargin: CGFloat = 0.08
    static let ropeGap: CGFloat = 0.02

    /// Thickness of the rope line on a stage `height` high: thin, but never too thin to see.
    static func ropeThickness(stageHeight height: CGFloat) -> CGFloat { max(2.5, height * 0.012) }

    /// Width of the soft light a lit rope line throws on the floor and the wall.
    static func ropeHalo(stageHeight height: CGFloat) -> CGFloat { height * 0.2 }

    /// The tidy stage for `specs`; `fixtures` and `specs` keep the order they were given in.
    ///
    /// - A rope (a light drawn as an arch, `FixtureShape.arch`) leaves the row and lies on the floor
    ///   line as one straight tube, from 8 % to 92 % of the width. Several ropes share that line from
    ///   left to right, a gap of 2 % of the width between two.
    /// - Every other light stands in the row of `init(size:specs:)`, in the order of its position from
    ///   left to right (lights at one x, or without a position, keep the order of the patch).
    /// - Where a light is in the room is not drawn: no light hangs on the wall, none is turned and none
    ///   is drawn smaller or larger. The returned `specs` say so (`position` nil, `rotation` 0, `scale` 1),
    ///   which is what `laserSlot(at:)` reads: a laser's beams open straight up.
    public static func tidy(size: CGSize, specs: [StageFixtureSpec]) -> StageLayout {
        func x(_ index: Int) -> Double {
            guard let x = specs[index].position?.x, x.isFinite else { return 0.5 }
            return x
        }
        func leftToRight(_ a: Int, _ b: Int) -> Bool { (x(a), a) < (x(b), b) }
        let ropes = specs.indices.filter { specs[$0].appearance.kind == .arch }.sorted(by: leftToRight)
        let standing = specs.indices.filter { specs[$0].appearance.kind != .arch }.sorted(by: leftToRight)

        var plain = specs
        for index in plain.indices {
            plain[index].position = nil
            plain[index].rotation = 0
            plain[index].scale = 1
        }
        var layout = StageLayout(size: size, specs: standing.map { plain[$0] })
        var fixtures = [Fixture?](repeating: nil, count: specs.count)
        for (place, index) in standing.enumerated() { fixtures[index] = layout.fixtures[place] }

        let left = size.width * ropeMargin, gap = size.width * ropeGap
        let count = CGFloat(max(1, ropes.count))
        let length = max(1, (size.width * (1 - 2 * ropeMargin) - gap * (count - 1)) / count)
        for (place, index) in ropes.enumerated() {
            let start = left + CGFloat(place) * (length + gap)
            fixtures[index] = rope(plain[index], from: start, to: start + length, floor: layout.floor, stageHeight: size.height)
        }
        layout.specs = plain
        layout.fixtures = fixtures.compactMap { $0 }
        return layout
    }

    /// A rope as a straight tube lying on the floor line from `start` to `end`. Its kind stays `arch`, so
    /// the renderer draws it as it draws every rope: a tube with a glow around it. Its label is under
    /// its left end, clear of a light standing in the middle of the row.
    private static func rope(
        _ spec: StageFixtureSpec, from start: CGFloat, to end: CGFloat, floor: CGFloat, stageHeight: CGFloat
    ) -> Fixture {
        let thickness = ropeThickness(stageHeight: stageHeight)
        let box = CGRect(x: start, y: floor, width: end - start, height: thickness)
        let outline = rect(box)
        let tube = Facet(
            points: outline, segment: 0, cob: cob(forZone: 0, element: 0, zones: spec.zones, cobs: spec.cobs), reflection: 1)
        return Fixture(
            kind: .arch, large: false, center: CGPoint(x: box.midX, y: box.midY), width: box.width, height: thickness,
            top: CGPoint(x: box.midX, y: box.minY), left: CGPoint(x: box.minX, y: box.maxY), right: CGPoint(x: box.maxX, y: box.maxY),
            outline: outline, hardware: [], facets: [tube], strips: [],
            labelCenter: CGPoint(x: start + min(22, box.width / 2), y: floor + 23),
            tube: [CGPoint(x: box.minX, y: box.midY), CGPoint(x: box.maxX, y: box.midY)],
            tubeThickness: thickness, tubeHalo: ropeHalo(stageHeight: stageHeight))
    }
}
