import Foundation

/// What the person should do next to get the shot.
struct Guidance: Equatable {
    enum Pan { case left, right, up, down }
    enum Zoom { case zoomIn, zoomOut }

    var pans: [Pan] = []
    var zoom: Zoom? = nil
    var subject: CGRect
    var target: CGPoint
    var isAligned: Bool { pans.isEmpty && zoom == nil }
}

/// The "taste" of the app. All positions run 0...1 from the top-left of the frame.
struct Composer {
    private var box: CGRect?
    private var target: CGPoint?
    private var aligned = false

    private let thirds: [CGPoint] = [
        CGPoint(x: 1.0 / 3, y: 1.0 / 3), CGPoint(x: 2.0 / 3, y: 1.0 / 3),
        CGPoint(x: 1.0 / 3, y: 2.0 / 3), CGPoint(x: 2.0 / 3, y: 2.0 / 3)
    ]

    mutating func reset() {
        box = nil
        target = nil
        aligned = false
    }

    mutating func update(with raw: CGRect, canZoomIn: Bool, canZoomOut: Bool) -> Guidance {
        // Smooth the detection so the arrows don't flicker.
        let smoothed: CGRect
        if let old = box, distance(center(old), center(raw)) < 0.3 {
            let k: CGFloat = 0.35
            smoothed = CGRect(x: old.minX + (raw.minX - old.minX) * k,
                              y: old.minY + (raw.minY - old.minY) * k,
                              width: old.width + (raw.width - old.width) * k,
                              height: old.height + (raw.height - old.height) * k)
        } else {
            smoothed = raw
            target = nil
            aligned = false
        }
        box = smoothed

        let c = center(smoothed)
        let size = max(smoothed.width, smoothed.height)
        let goal = chooseTarget(for: c, size: size)
        target = goal

        // Looser limits once aligned, so "hold still" doesn't blink on and off.
        let slack: CGFloat = aligned ? 0.04 : 0
        let tolerance = 0.07 + slack
        let dx = c.x - goal.x
        let dy = c.y - goal.y

        var result = Guidance(subject: smoothed, target: goal)
        // Subject right of the target: turn the camera right, so it slides left.
        if dx > tolerance { result.pans.append(.right) }
        if dx < -tolerance { result.pans.append(.left) }
        if dy > tolerance { result.pans.append(.down) }
        if dy < -tolerance { result.pans.append(.up) }

        if size < 0.35 - slack && canZoomIn { result.zoom = .zoomIn }
        if size > 0.8 + slack && canZoomOut { result.zoom = .zoomOut }

        aligned = result.isAligned
        return result
    }

    private func chooseTarget(for c: CGPoint, size: CGFloat) -> CGPoint {
        // Big subjects look best centred; small ones on a rule-of-thirds point.
        let middle = CGPoint(x: 0.5, y: 0.5)
        if size > 0.55 { return middle }
        let nearest = thirds.min { distance($0, c) < distance($1, c) } ?? middle
        // Stick with the current target unless another is clearly closer.
        if let current = target, current != middle,
           distance(current, c) - distance(nearest, c) < 0.1 {
            return current
        }
        return nearest
    }

    private func center(_ r: CGRect) -> CGPoint { CGPoint(x: r.midX, y: r.midY) }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = a.x - b.x
        let dy = a.y - b.y
        return (dx * dx + dy * dy).squareRoot()
    }
}
