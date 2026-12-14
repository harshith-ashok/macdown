import Foundation

/// The steps of View > Zoom In and Zoom Out. Both panes use the same scale.
@objc(MPViewScale)
final class ViewScale: NSObject {
    static let steps: [Double] = [0.5, 0.6, 0.7, 0.8, 0.9, 1, 1.1, 1.25, 1.4, 1.6, 1.8, 2, 2.5, 3]

    /// A stored value of 0 (never set) is actual size.
    @objc static func normalized(_ scale: Double) -> Double {
        scale > 0 ? min(max(scale, steps.first!), steps.last!) : 1
    }

    @objc(largerThan:) static func larger(than scale: Double) -> Double {
        steps.first { $0 > normalized(scale) + 0.001 } ?? steps.last!
    }

    @objc(smallerThan:) static func smaller(than scale: Double) -> Double {
        steps.last { $0 < normalized(scale) - 0.001 } ?? steps.first!
    }
}
