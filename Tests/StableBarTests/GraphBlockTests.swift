import Foundation
import SwiftUI
import Testing
@testable import StableBar

@Test func graphFillAndScrubAreOffUnlessSet() throws {
    func block(_ json: String) throws -> PopupBlock { try JSONDecoder().decode(PopupBlock.self, from: Data(json.utf8)) }
    guard case let .graph(_, _, _, _, fill, scrub) = try block(#"{"type":"graph","height":40}"#).content else {
        Issue.record("Not a graph")
        return
    }
    #expect(!fill && !scrub)
    guard case let .graph(_, _, _, _, filled, scrubbed) = try block(#"{"type":"graph","height":40,"fill":true,"scrub":true}"#).content else {
        Issue.record("Not a graph")
        return
    }
    #expect(filled && scrubbed)
}

@Test func thePointerFindsTheNearestSample() {
    #expect(Sparkline.index(at: 0, width: 590, count: 60) == 0)
    #expect(Sparkline.index(at: 104, width: 590, count: 60) == 10)
    #expect(Sparkline.index(at: 106, width: 590, count: 60) == 11)
    #expect(Sparkline.index(at: 700, width: 590, count: 60) == 59)
    // Ten samples sit at the right edge.
    #expect(Sparkline.index(at: 590, width: 590, count: 10) == 9)
    #expect(Sparkline.index(at: 500, width: 590, count: 10) == 0)
    #expect(Sparkline.index(at: 480, width: 590, count: 10) == nil)
    #expect(Sparkline.index(at: 10, width: 590, count: 0) == nil)
    #expect(Sparkline.index(at: 10, width: 0, count: 60) == nil)
}

@Test func theFilledAreaLiesUnderTheLine() {
    let area = SparklineArea(samples: Array(repeating: 0.5, count: 30)).path(in: CGRect(x: 0, y: 0, width: 590, height: 40))
    #expect(area.contains(CGPoint(x: 500, y: 30)))
    #expect(!area.contains(CGPoint(x: 500, y: 10)))
    #expect(!area.contains(CGPoint(x: 200, y: 30)), "No samples there yet")
    #expect(SparklineArea(samples: [0.5]).path(in: CGRect(x: 0, y: 0, width: 590, height: 40)).isEmpty)
}
