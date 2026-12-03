import XCTest
@testable import RehabitCore

final class BodyMapTests: XCTestCase {
    func testEveryTissueIsDrawnAndNoRegionIsUnknown() {
        let library = Library.standard
        let drawn = Set(BodyMap.regions.map(\.tissue))
        XCTAssertEqual(drawn, Set(library.tissues.map(\.id)))
        for region in BodyMap.regions { XCTAssertNotNil(library.tissue(region.tissue), region.tissue) }
        // Tendons are the distinct small shapes.
        let tendons = Set(library.tissues.filter { $0.kind == "tendon" }.map(\.id))
        XCTAssertEqual(Set(BodyMap.regions.filter(\.isTendon).map(\.tissue)), tendons)
        XCTAssertEqual(Set(BodyMap.regions(.front).map(\.tissue)).intersection(BodyMap.regions(.back).map(\.tissue)),
                       ["side_delt", "forearm"])
    }

    func testEveryPathInTheDrawingParses() {
        XCTAssertNotNil(BodyPath(svg: BodyFigureData.silhouetteHalf))
        for raw in BodyFigureData.regions {
            XCTAssertNotNil(BodyPath(svg: raw.outline), raw.tissue)
            for crease in raw.creases { XCTAssertNotNil(BodyPath(svg: crease), raw.tissue) }
            if let hit = raw.hit { XCTAssertNotNil(BodyPath(svg: hit), raw.tissue) }
        }
        for raw in BodyFigureData.details { XCTAssertNotNil(BodyPath(svg: raw.path)) }
        XCTAssertEqual(BodyMap.regions.count, BodyFigureData.regions.count)
        XCTAssertEqual(BodyMap.details.count, BodyFigureData.details.count)
        // One region per tissue and view.
        XCTAssertEqual(Set(BodyMap.regions.map { $0.view.rawValue + $0.tissue }).count, BodyMap.regions.count)
    }

    func testRegionsStayOnTheirHalfAndInsideTheFigure() {
        let centre = BodyMap.size.width / 2
        for region in BodyMap.regions {
            for (name, path) in [("outline", region.outline), ("hit", region.hit)] {
                let box = path.bounds
                XCTAssertLessThan(box.maxX, centre, "\(region.tissue) \(name)")           // the viewer's left half
                XCTAssertGreaterThan(box.minX, 0, "\(region.tissue) \(name)")
                XCTAssertGreaterThan(box.minY, 0, "\(region.tissue) \(name)")
                XCTAssertLessThan(box.maxY, BodyMap.size.height, "\(region.tissue) \(name)")
            }
            // Closed, one piece, and big enough to see and to tap.
            XCTAssertEqual(region.outline.elements.last, .close, region.tissue)
            XCTAssertEqual(region.outline.polygons().count, 1, region.tissue)
            let box = region.outline.bounds
            XCTAssertGreaterThan(region.outline.area, region.isTendon ? 60 : 250, region.tissue)
            XCTAssertGreaterThan(min(box.maxX - box.minX, box.maxY - box.minY), region.isTendon ? 5 : 8, region.tissue)
            // A tap target is at least about 12 points across on a phone (a figure unit is about 0.8 points).
            let hit = region.hit.bounds
            XCTAssertGreaterThanOrEqual(min(hit.maxX - hit.minX, hit.maxY - hit.minY), region.isTendon ? 15 : 8, region.tissue)
            for crease in region.creases {
                // A crease crosses its own region.
                XCTAssertTrue(crease.polygons().flatMap { $0 }.contains { region.outline.contains($0) }, region.tissue)
            }
        }
        for detail in BodyMap.details {
            let box = detail.path.bounds
            XCTAssertLessThanOrEqual(box.maxX, centre)
            XCTAssertGreaterThan(box.minX, 0)
            XCTAssertTrue(detail.path.polygons().flatMap { $0 }.allSatisfy { BodyMap.silhouette.contains($0) })
        }
    }

    func testEveryRegionLiesInsideTheSilhouetteAndClearOfTheOthers() {
        let body = BodyMap.silhouette
        for view in BodyView.allCases {
            let regions = BodyMap.regions(view)
            for region in regions {
                let points = region.outline.polygons().flatMap { $0 }
                XCTAssertTrue(points.allSatisfy { body.contains($0) }, "\(region.tissue) leaves the body")
                for other in regions where other.tissue != region.tissue {
                    XCTAssertFalse(points.contains { other.outline.contains($0) }, "\(region.tissue) overlaps \(other.tissue)")
                }
            }
        }
    }

    func testTheSilhouetteIsOneClosedSymmetricOutline() {
        let body = BodyMap.silhouette, half = BodyMap.silhouetteHalf
        XCTAssertEqual(body.elements.last, .close)
        XCTAssertEqual(body.polygons().count, 1)
        XCTAssertEqual(body.mirrored.area, body.area, accuracy: 1e-6)
        // The half starts and ends on the centre line and never crosses it.
        let points = half.polygons()[0]
        XCTAssertEqual(points.first?.x, BodyMap.size.width / 2)
        XCTAssertEqual(points.last?.x, BodyMap.size.width / 2)
        XCTAssertTrue(points.allSatisfy { $0.x <= BodyMap.size.width / 2 + 1e-9 })
        let box = body.bounds
        XCTAssertGreaterThan(box.minX, 0); XCTAssertLessThan(box.maxX, BodyMap.size.width)
        XCTAssertGreaterThan(box.minY, 0); XCTAssertLessThan(box.maxY, BodyMap.size.height)
        XCTAssertEqual(box.minX, BodyMap.size.width - box.maxX, accuracy: 1e-9)
        // Symmetric: a point is inside exactly when its mirror image is.
        for x in stride(from: 1.37, to: 100, by: 3.41) {
            for y in stride(from: 1.37, to: BodyMap.size.height, by: 3.41) {
                XCTAssertEqual(body.contains(BodyPoint(x, y)), body.contains(BodyPoint(BodyMap.size.width - x, y)), "\(x), \(y)")
            }
        }
        // About eight heads tall: the head ends where the neck's corner is, near y 62.
        XCTAssertTrue(body.contains(BodyPoint(100, 30)) && body.contains(BodyPoint(50, 120)) && body.contains(BodyPoint(82, 440)))
        XCTAssertFalse(body.contains(BodyPoint(60, 160)))       // between the arm and the waist
        XCTAssertFalse(body.contains(BodyPoint(100, 330)))      // between the knees
    }

    func testMirroredHalvesAreExact() {
        for region in BodyMap.regions {
            let mirrored = region.outline.mirrored
            XCTAssertEqual(mirrored.elements.count, region.outline.elements.count)
            // Point for point, the same distance from the centre line at the same height.
            for (p, q) in zip(region.outline.polygons(steps: 3)[0], mirrored.polygons(steps: 3)[0]) {
                XCTAssertEqual(q.x - 100, 100 - p.x, accuracy: 1e-9, region.tissue)
                XCTAssertEqual(q.y, p.y, region.tissue)
            }
            let a = region.outline.bounds, b = mirrored.bounds
            XCTAssertEqual(b.minX, BodyMap.size.width - a.maxX, accuracy: 1e-9)
            XCTAssertEqual(b.maxX, BodyMap.size.width - a.minX, accuracy: 1e-9)
            XCTAssertEqual(mirrored.area, region.outline.area, accuracy: 1e-6)
        }
    }

    func testATapLandsOnTheRegionUnderItAndTendonsWin() throws {
        for view in BodyView.allCases {
            for region in BodyMap.regions(view) {
                // A point well inside the shape: the middle of its widest row near the centre of its box.
                let box = region.outline.bounds
                let y = (box.minY + box.maxY) / 2
                let inside = stride(from: box.minX, through: box.maxX, by: 0.25).filter { region.outline.contains(BodyPoint($0, y)) }
                let x = try XCTUnwrap(inside.isEmpty ? nil : inside[inside.count / 2], region.tissue)
                let left = try XCTUnwrap(BodyMap.region(at: BodyPoint(x, y), in: view))
                XCTAssertEqual(left.region.tissue, region.tissue)
                XCTAssertTrue(left.onViewerLeft)
                let right = try XCTUnwrap(BodyMap.region(at: BodyPoint(BodyMap.size.width - x, y), in: view))
                XCTAssertEqual(right.region.tissue, region.tissue)
                XCTAssertFalse(right.onViewerLeft)
            }
            // Tendons are drawn last, and a tap just outside the band still finds it.
            let regions = BodyMap.regions(view)
            let firstTendon = try XCTUnwrap(regions.firstIndex(where: \.isTendon))
            XCTAssertTrue(regions[firstTendon...].allSatisfy(\.isTendon))
            for tendon in regions where tendon.isTendon {
                let box = tendon.outline.bounds
                XCTAssertNotEqual(tendon.hit, tendon.outline)
                XCTAssertGreaterThan(tendon.hit.area, tendon.outline.area * 2)
                let beside = BodyPoint(box.minX - 3, (box.minY + box.maxY) / 2)
                XCTAssertFalse(tendon.outline.contains(beside))
                XCTAssertEqual(BodyMap.region(at: beside, in: view)?.region.tissue, tendon.tissue)
            }
        }
        // The head, a hand and the space beside the body belong to no tissue.
        XCTAssertNil(BodyMap.region(at: BodyPoint(100, 30), in: .front))
        XCTAssertNil(BodyMap.region(at: BodyPoint(28, 255), in: .back))
        XCTAssertNil(BodyMap.region(at: BodyPoint(10, 200), in: .front))
    }

    func testSVGPathReading() throws {
        let p = BodyPoint.init
        XCTAssertEqual(BodyPath(svg: "M10,20 L30,40 Z")?.elements, [.move(p(10, 20)), .line(p(30, 40)), .close])
        // Relative commands, repeated arguments, and numbers run together.
        XCTAssertEqual(BodyPath(svg: "m10 20l5-5 5 5h10v-4H0V0z")?.elements,
                       [.move(p(10, 20)), .line(p(15, 15)), .line(p(20, 20)), .line(p(30, 20)), .line(p(30, 16)),
                        .line(p(0, 16)), .line(p(0, 0)), .close])
        XCTAssertEqual(BodyPath(svg: "M0,0C1,2 3,4 5,6c1,1 2,2 3,3")?.elements,
                       [.move(p(0, 0)), .curve(to: p(5, 6), control1: p(1, 2), control2: p(3, 4)),
                        .curve(to: p(8, 9), control1: p(6, 7), control2: p(7, 8))])
        XCTAssertEqual(BodyPath(svg: "M1.5.5 2 3")?.elements, [.move(p(1.5, 0.5)), .line(p(2, 3))])
        XCTAssertEqual(BodyPath(svg: "M1e1,2E0 L-1.5e-1,0")?.elements, [.move(p(10, 2)), .line(p(-0.15, 0))])
        // A quadratic curve becomes the same curve as a cubic.
        let quad = try XCTUnwrap(BodyPath(svg: "M0,0 Q30,60 60,0"))
        XCTAssertEqual(quad.elements, [.move(p(0, 0)), .curve(to: p(60, 0), control1: p(20, 40), control2: p(40, 40))])
        XCTAssertEqual(quad.polygons(steps: 2)[0][1], p(30, 30))
        XCTAssertEqual(BodyPath(svg: "M0,0 q30,60 60,0 q30,-60 60,0")?.elements.count, 3)
        // After a close, the pen is back at the start of the piece.
        XCTAssertEqual(BodyPath(svg: "M10,10 l10,0 z l0,5")?.elements.last, .line(p(10, 15)))
        // Not paths.
        for bad in ["", "L10,10", "M10", "M10,10 L5", "M0,0 A5,5 0 0 1 10,10", "M0,0 C1,2 3,4", "M0,0 Z 5", "Mx,y", "10,10"] {
            XCTAssertNil(BodyPath(svg: bad), bad)
        }
    }

    func testPathGeometry() throws {
        let square = try XCTUnwrap(BodyPath(svg: "M10,10 H30 V30 H10 Z"))
        XCTAssertEqual(square.area, 400, accuracy: 1e-9)
        XCTAssertTrue(square.contains(BodyPoint(20, 20)))
        XCTAssertFalse(square.contains(BodyPoint(31, 20)))
        let box = square.bounds
        XCTAssertEqual([box.minX, box.minY, box.maxX, box.maxY], [10, 10, 30, 30])
        XCTAssertEqual(square.mirrored.bounds.minX, 170)
        // A circle of four curves: the box and the area include the bulge.
        let k = 0.5522847498 * 10
        let circle = try XCTUnwrap(BodyPath(svg: "M50,40 C\(50 + k),40 60,\(50 - k) 60,50 C60,\(50 + k) \(50 + k),60 50,60 C\(50 - k),60 40,\(50 + k) 40,50 C40,\(50 - k) \(50 - k),40 50,40 Z"))
        XCTAssertEqual(circle.area, Double.pi * 100, accuracy: 1.5)
        XCTAssertEqual(circle.bounds.maxX, 60, accuracy: 1e-6)
        XCTAssertTrue(circle.contains(BodyPoint(57, 57)) && !circle.contains(BodyPoint(58, 58)))
        // Reversing an open path keeps its shape; joining it to its mirror closes an outline.
        let open = try XCTUnwrap(BodyPath(svg: "M100,0 C80,0 70,10 70,20 L80,40 L100,50"))
        let back = try XCTUnwrap(open.reversed)
        XCTAssertEqual(back.elements, [.move(BodyPoint(100, 50)), .line(BodyPoint(80, 40)), .line(BodyPoint(70, 20)),
                                       .curve(to: BodyPoint(100, 0), control1: BodyPoint(70, 10), control2: BodyPoint(80, 0))])
        XCTAssertEqual(back.reversed, open)
        let whole = open.closed(with: try XCTUnwrap(open.mirrored.reversed))
        XCTAssertEqual(whole.polygons().count, 1)
        XCTAssertEqual(whole.elements.last, .close)
        XCTAssertEqual(whole.area, 2 * open.closed(with: BodyPath([])).area, accuracy: 1e-6)
        XCTAssertNil(square.reversed)
    }

    /// The worst bug this screen could have is a side drawn on the wrong half.
    func testSidesFaceTheRightWay() {
        // Facing the person: their right arm is on the viewer's left.
        XCTAssertEqual(BodyView.front.side(onViewerLeft: true), .right)
        XCTAssertEqual(BodyView.front.side(onViewerLeft: false), .left)
        // From behind: their left is on the viewer's left.
        XCTAssertEqual(BodyView.back.side(onViewerLeft: true), .left)
        XCTAssertEqual(BodyView.back.side(onViewerLeft: false), .right)
        XCTAssertFalse(BodyView.front.isOnViewerLeft(.left))
        XCTAssertTrue(BodyView.back.isOnViewerLeft(.left))
    }

    private func week(_ week: Double, usual: Double) -> TissueWeek {
        TissueWeek(tissue: Library.standard.tissue("quads")!, side: .left, week: week, usualWeek: usual)
    }

    func testHeatLevels() {
        // No load is empty in both readings, never the lowest colour.
        XCTAssertEqual(HeatLevel(nil, reading: .thisWeek, maxWeek: 100), .empty)
        XCTAssertEqual(HeatLevel(week(0, usual: 40), reading: .versusUsual, maxWeek: 100), .empty)
        // This week: against the most-loaded tissue.
        XCTAssertEqual(HeatLevel(week(25, usual: 0), reading: .thisWeek, maxWeek: 100), .value(0.25))
        XCTAssertEqual(HeatLevel(week(100, usual: 0), reading: .thisWeek, maxWeek: 100), .value(1))
        // Versus usual: a new tissue has no ratio and is marked, not coloured.
        XCTAssertEqual(HeatLevel(week(25, usual: 0), reading: .versusUsual, maxWeek: 100), .new)
        XCTAssertEqual(HeatLevel(week(40, usual: 40), reading: .versusUsual, maxWeek: 100), .value(0))
        XCTAssertEqual(HeatLevel(week(80, usual: 40), reading: .versusUsual, maxWeek: 100), .value(1))
        XCTAssertEqual(HeatLevel(week(20, usual: 40), reading: .versusUsual, maxWeek: 100), .value(-1))
        // Clamped beyond half and double.
        XCTAssertEqual(HeatLevel(week(400, usual: 40), reading: .versusUsual, maxWeek: 400), .value(1))
        XCTAssertEqual(HeatLevel(week(2, usual: 40), reading: .versusUsual, maxWeek: 100), .value(-1))
        XCTAssertEqual(HeatLevel.position(ofRatio: 1.5), log2(1.5), accuracy: 1e-12)
    }
}

final class LoadDetailTests: XCTestCase {
    var clock = Date(timeIntervalSince1970: 1_763_300_000)

    func testContributionsWeeklyBarsAndSteppingBack() throws {
        let model = AppModel(store: try Store(path: ":memory:"), zone: TimeZone(identifier: "America/Detroit")!,
                             now: { [unowned self] in self.clock })
        func entry(_ name: String) -> CatalogueExercise { model.library.catalogue.first { $0.name == name }! }
        func session(_ items: [(String, Side, Double)]) {
            model.startWorkout()
            for (name, side, reps) in items {
                var s = model.addSet(entry(name), side: side)!
                s.reps = reps; s.loadValue = 50
                model.update(s)
            }
            model.finishWorkout()
        }
        // Three weeks ago: squats only. This week: squats, and leg extensions on the left.
        session([("Squat (Barbell)", .both, 10)])
        clock.addTimeInterval(21 * 86_400)
        session([("Squat (Barbell)", .both, 10), ("Single-Leg Extension (Machine)", .left, 12)])

        let left = model.tissueDetail("quads", side: .left)
        let right = model.tissueDetail("quads", side: .right)
        XCTAssertEqual(left.weekly.count, 5)
        XCTAssertGreaterThan(left.week, right.week)                  // the extension was left only
        XCTAssertEqual(left.contributions.map(\.exercise).sorted(),
                       ["Single-Leg Extension (Machine)", "Squat (Barbell)"])
        XCTAssertEqual(right.contributions.map(\.exercise), ["Squat (Barbell)"])
        XCTAssertEqual(left.contributions.map(\.dose).reduce(0, +), left.week, accuracy: 1e-9)
        // A set with both sides counts in full on each side.
        let squatLeft = left.contributions.first { $0.exercise == "Squat (Barbell)" }!.dose
        XCTAssertEqual(squatLeft, right.week, accuracy: 1e-9)
        XCTAssertEqual(left.weekly[1], right.weekly[1], accuracy: 1e-9)   // three weeks back, squats only
        XCTAssertGreaterThan(left.weekly[1], 0)

        // The week view and the detail agree, and stepping back a week moves both.
        let weeks = model.tissueWeeks()
        XCTAssertEqual(weeks.first { $0.tissue.id == "quads" && $0.side == .left }?.week ?? -1, left.week, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(left.usualWeek), try XCTUnwrap(weeks.first { $0.tissue.id == "quads" && $0.side == .left }!.usualWeek), accuracy: 1e-9)
        let lastWeek = model.tissueWeeks(weeksAgo: 1)
        XCTAssertEqual(lastWeek.first { $0.tissue.id == "quads" && $0.side == .left }?.week ?? 0, 0)
        let threeBack = model.tissueDetail("quads", side: .left, weeksAgo: 3)
        XCTAssertGreaterThan(threeBack.week, 0)
        XCTAssertEqual(threeBack.contributions.map(\.exercise), ["Squat (Barbell)"])
        XCTAssertEqual(model.injuredTissueSides, [:])
    }
}
