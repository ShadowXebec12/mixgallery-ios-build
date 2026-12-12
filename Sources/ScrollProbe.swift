import UIKit

/// Simulator speed test only (launch argument `-uiTestScrollProbe`): scrolls the grid by itself without a
/// pause and counts tiles that are on screen without their thumbnail, frame by frame. A UI test cannot do
/// that from outside, it waits for the app to be idle after every swipe. The result goes to the grid's
/// accessibility label.
final class ScrollProbe: NSObject {
    static let on = ProcessInfo.processInfo.arguments.contains("-uiTestScrollProbe")

    private weak var cv: UICollectionView?
    private var link: CADisplayLink?
    /// points per second, seconds of nonstop scrolling. Speed 0 = jump far down instead.
    private let legs: [(String, CGFloat, Double)] = [("slow", 900, 12), ("medium", 1600, 12), ("quick", 2400, 12),
                                                     ("jump", 0, 0), ("jump", 0, 0), ("jump", 0, 0), ("jump", 0, 0)]
    private var leg = -1
    private var scrolling = false
    private var t0: CFTimeInterval = 0
    private var last: CFTimeInterval = 0
    private var blank = 0, seen = 0
    private var out: [String] = []

    init(_ cv: UICollectionView) {
        self.cv = cv
        super.init()
        let l = CADisplayLink(target: self, selector: #selector(tick))
        l.add(to: .main, forMode: .common)
        link = l
        t0 = CACurrentMediaTime()
    }

    private func blanks(_ cv: UICollectionView) -> (Int, Int) {
        let vis = cv.visibleCells.filter { $0.frame.intersects(cv.bounds) }
        return (vis.filter { $0.accessibilityValue != "thumb" }.count, vis.count)
    }

    private func next(_ cv: UICollectionView, _ now: CFTimeInterval) {
        leg += 1
        guard leg < legs.count else {
            link?.invalidate()
            link = nil
            cv.accessibilityLabel = "probe done | " + out.joined(separator: " | ")
            return
        }
        t0 = now
        blank = 0
        seen = 0
        scrolling = legs[leg].1 > 0
        if !scrolling { cv.setContentOffset(CGPoint(x: 0, y: cv.contentOffset.y + 40_000), animated: false) }
    }

    @objc private func tick() {
        guard let cv = cv else { link?.invalidate(); return }
        let now = CACurrentMediaTime()
        let dt = min(now - last, 0.1)
        last = now
        if leg < 0 {
            // start once the whole album is laid out and the first screen had its time
            if cv.numberOfSections == 0 || cv.numberOfItems(inSection: 0) < 1000 { t0 = now } else if now - t0 > 5 { next(cv, now) }
            return
        }
        guard leg < legs.count else { return }
        let (name, speed, secs) = legs[leg]
        let (b, n) = blanks(cv)
        if scrolling {
            blank += b
            seen += n
            cv.setContentOffset(CGPoint(x: 0, y: cv.contentOffset.y + speed * CGFloat(dt)), animated: false)
            if now - t0 >= secs { scrolling = false; t0 = now }
        } else if now - t0 > 0.05, b == 0 || now - t0 > 10 {
            let pct = seen > 0 ? String(format: "%.1f%% blank while scrolling, ", 100 * Double(blank) / Double(seen)) : ""
            out.append(name + ": " + pct + (b == 0 ? String(format: "full %.2f s after the stop", now - t0) : "\(b) tiles STILL BLANK after 10 s"))
            next(cv, now)
        }
    }
}
