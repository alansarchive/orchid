import CoreGraphics
import Foundation

/// How a sideways swipe comes to rest. It slows down from the speed it was let go at, in one curve that ends exactly on a day,
/// so there's no stop halfway and no pull towards a day afterwards.
struct Coast {
    /// A finger's distance counts for a little more than itself, and a swipe carries on for about a third of a second at its own speed.
    static let gain: CGFloat = 1.1, reach: CGFloat = 0.33
    /// The quickest way to come to rest, per second. The slowest depends on the speed: let go at a standstill, half a day shouldn't take long.
    private static let firm: CGFloat = 14
    private static func soft(_ speed: CGFloat) -> CGFloat { 8 - 4.8 * min(1, abs(speed) / 900) }

    let day: Int, end: CGFloat
    private let away: CGFloat, push: CGFloat, rate: CGFloat

    /// From `x`, at `speed` points a second, over days this wide.
    init(x: CGFloat, speed: CGFloat, width: CGFloat, last: Int) {
        let far = (x + speed * Self.reach) / width
        var to = far.rounded()
        // A flick always gets to the next day, and never turns back.
        if abs(speed) > 240 {
            if speed > 0, to * width <= x + speed / Self.firm { to = ((x + speed / Self.firm) / width).rounded(.up) }
            if speed < 0, to * width >= x + speed / Self.firm { to = ((x + speed / Self.firm) / width).rounded(.down) }
        }
        day = min(max(0, Int(to)), last); end = CGFloat(day) * width
        away = x - end
        let own = away == 0 ? 0 : -speed / away
        rate = min(Self.firm, max(Self.soft(speed), own))
        push = speed + rate * away
    }
    func place(_ t: CGFloat) -> CGFloat { end + (away + push * t) * exp(-rate * t) }
    func isDone(_ t: CGFloat) -> Bool { t > 0.1 && abs(away + push * t) * exp(-rate * t) < 0.3 }
}
