import AppKit
import QuartzCore

/// Синхронная GPU-анимация фоновой полоски, показывающая активный подсчёт размера папки.
@MainActor
enum RowProgressShimmer {
    static let cycleDuration: CFTimeInterval = 1.6
    static let layerName = "macComander.sizeCalculationShimmerLayer"
    static let animationKey = "macComander.sizeCalculationShimmer"

    /// Выравнивает старт анимации по общей временной решётке, чтобы полоски во всех строках бежали синхронно.
    static func synchronizedBeginTime(
        for layer: CALayer,
        now: CFTimeInterval = CACurrentMediaTime(),
        duration: CFTimeInterval = cycleDuration
    ) -> CFTimeInterval {
        let localNow = layer.convertTime(now, from: nil)
        guard duration > 0 else { return localNow }
        let phase = localNow.truncatingRemainder(dividingBy: duration)
        let normalized = phase >= 0 ? phase : phase + duration
        return localNow - normalized
    }

    static func synchronizedTimeOffset(
        now: CFTimeInterval = CACurrentMediaTime(),
        duration: CFTimeInterval = cycleDuration
    ) -> CFTimeInterval {
        guard duration > 0 else { return 0 }
        let phase = now.truncatingRemainder(dividingBy: duration)
        return phase >= 0 ? phase : phase + duration
    }

    static func update(on view: NSView, isActive: Bool, accentColor: NSColor, forceRestart: Bool = false) {
        guard isActive else {
            if let existing = findShimmerLayer(on: view) {
                existing.removeAllAnimations()
                existing.removeFromSuperlayer()
            }
            return
        }
        view.wantsLayer = true
        guard let hostLayer = view.layer else { return }

        let gradient: CAGradientLayer
        if let existing = findShimmerLayer(on: view) {
            gradient = existing
        } else {
            let created = CAGradientLayer()
            created.name = layerName
            created.startPoint = CGPoint(x: 0, y: 0.5)
            created.endPoint = CGPoint(x: 1, y: 0.5)
            created.locations = [0.0, 0.5, 1.0]
            created.zPosition = 0
            hostLayer.insertSublayer(created, at: 0)
            gradient = created
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = view.bounds
        gradient.colors = [
            NSColor.clear.cgColor,
            accentColor.withAlphaComponent(0.26).cgColor,
            NSColor.clear.cgColor
        ]
        CATransaction.commit()

        if forceRestart || gradient.animation(forKey: animationKey) == nil {
            gradient.removeAnimation(forKey: animationKey)
            let anim = CABasicAnimation(keyPath: "locations")
            anim.fromValue = [-0.35, -0.175, 0.0] as [NSNumber]
            anim.toValue = [1.0, 1.175, 1.35] as [NSNumber]
            anim.duration = cycleDuration
            anim.repeatCount = .infinity
            anim.isRemovedOnCompletion = false
            anim.beginTime = 0
            anim.timeOffset = synchronizedTimeOffset()
            gradient.add(anim, forKey: animationKey)
        }
    }

    static func hasActiveAnimation(on view: NSView) -> Bool {
        findShimmerLayer(on: view)?.animation(forKey: animationKey) != nil
    }

    static func layout(on view: NSView) {
        guard let gradient = findShimmerLayer(on: view) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = view.bounds
        CATransaction.commit()
    }

    private static func findShimmerLayer(on view: NSView) -> CAGradientLayer? {
        view.layer?.sublayers?.first(where: { $0.name == layerName }) as? CAGradientLayer
    }
}
