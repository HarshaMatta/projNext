import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
import QuartzCore

/// Stores mutable properties without triggering SwiftUI view updates.
@propertyWrapper
public struct NonReactiveState<Value>: DynamicProperty {
    private class ReferenceStore {
        var value: Value
        init(_ value: Value) { self.value = value }
    }
    
    private let store: ReferenceStore
    
    public init(wrappedValue: Value) {
        self.store = ReferenceStore(wrappedValue)
    }
    
    public var wrappedValue: Value {
        get { store.value }
        nonmutating set { store.value = newValue }
    }
}

#if canImport(UIKit)
/// A gesture recognizer that filters movements based on axis-specific velocity constraints.
public final class AxisLockedPanGestureRecognizer: UIPanGestureRecognizer {
    public enum AxisLock {
        case vertical
        case horizontal
    }
    
    public var targetedAxis: AxisLock = .vertical
    public var angularLimitThreshold: CGFloat = 45.0 // Degrees off-axis
    
    private var startTouchPoint: CGPoint = .zero
    
    public override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        if let initialTouch = touches.first {
            startTouchPoint = initialTouch.location(in: self.view)
        }
    }
    
    public override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        
        // Only evaluate direction during the initial interaction phase
        guard state == .possible else { return }
        
        let vel = velocity(in: view)
        let absX = abs(vel.x)
        let absY = abs(vel.y)
        
        // Discard low-velocity, noisy touch inputs
        guard absX > 15 || absY > 15 else { return }
        
        // Convert threshold angle to tangent limit
        let limitTangent = tan(angularLimitThreshold * .pi / 180.0)
        
        switch targetedAxis {
        case .vertical:
            if absY == 0 || (absX / absY) > limitTangent {
                // Horizontal movement dominates; fail vertical drag immediately
                state = .failed
            }
        case .horizontal:
            if absX == 0 || (absY / absX) > limitTangent {
                // Vertical movement dominates; fail horizontal drag immediately
                state = .failed
            }
        }
    }
}

/// A SwiftUI gesture wrapper integrating the directional pan gesture with coordinate conversion.
@available(iOS 18.0, *)
public struct DirectionalPanGesture: UIGestureRecognizerRepresentable {
    public typealias UIGestureRecognizerType = AxisLockedPanGestureRecognizer
    
    public let axis: AxisLockedPanGestureRecognizer.AxisLock
    public var onGestureChanged: (CGPoint, CGPoint) -> Void
    public var onGestureEnded: (CGPoint) -> Void
    
    public init(
        axis: AxisLockedPanGestureRecognizer.AxisLock,
        onGestureChanged: @escaping (CGPoint, CGPoint) -> Void,
        onGestureEnded: @escaping (CGPoint) -> Void
    ) {
        self.axis = axis
        self.onGestureChanged = onGestureChanged
        self.onGestureEnded = onGestureEnded
    }
    
    public func makeUIGestureRecognizer(context: Context) -> AxisLockedPanGestureRecognizer {
        let gesture = AxisLockedPanGestureRecognizer()
        gesture.targetedAxis = axis
        gesture.delegate = context.coordinator
        return gesture
    }
    
    public func updateUIGestureRecognizer(_ uiGestureRecognizer: AxisLockedPanGestureRecognizer, context: Context) {
        uiGestureRecognizer.targetedAxis = axis
    }
    
    public func handleUIGestureRecognizerAction(_ recognizer: AxisLockedPanGestureRecognizer, context: Context) {
        // Use the coordinate space converter to normalize coordinates within the SwiftUI view
        guard let localTranslation = context.converter.localTranslation else { return }
        let currentVelocity = recognizer.velocity(in: recognizer.view)
        
        switch recognizer.state {
        case .changed:
            onGestureChanged(localTranslation, currentVelocity)
        case .ended, .cancelled:
            onGestureEnded(currentVelocity)
        default:
            break
        }
    }
    
    public func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }
    
    public final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        // Coordinate simultaneous execution rules with parent elements 
        public func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            // Prevent scrolling interactions if a drag is actively recognized
            if otherGestureRecognizer is UIPanGestureRecognizer {
                return false
            }
            return true
        }
        
        public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? AxisLockedPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: pan.view)
            
            if pan.targetedAxis == .vertical {
                return abs(velocity.y) > abs(velocity.x)
            } else {
                return abs(velocity.x) > abs(velocity.y)
            }
        }
    }
}

/// A modifier that directly alters the backing CALayer's transform, bypassing SwiftUI layout calculations.
public struct CALayerDirectTransformModifier: ViewModifier {
    let targetedAxis: AxisLockedPanGestureRecognizer.AxisLock
    let touchHeightThreshold: CGFloat?
    let onGestureAction: (UIPanGestureRecognizer, CALayer) -> Void
    
    public func body(content: Content) -> some View {
        content
           .background(
                CALayerBridgeRepresentable(
                    targetedAxis: targetedAxis,
                    touchHeightThreshold: touchHeightThreshold,
                    onGestureAction: onGestureAction
                )
            )
    }
}

private struct CALayerBridgeRepresentable: UIViewRepresentable {
    let targetedAxis: AxisLockedPanGestureRecognizer.AxisLock
    let touchHeightThreshold: CGFloat?
    let onGestureAction: (UIPanGestureRecognizer, CALayer) -> Void
    
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        
        let gesture = AxisLockedPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        gesture.targetedAxis = targetedAxis
        gesture.delegate = context.coordinator
        view.addGestureRecognizer(gesture)
        
        context.coordinator.gestureAction = onGestureAction
        context.coordinator.touchHeightThreshold = touchHeightThreshold
        return view
    }
    
    func updateUIView(_ uiView: UIView, context: Context) {
        if let gesture = uiView.gestureRecognizers?.first as? AxisLockedPanGestureRecognizer {
            gesture.targetedAxis = targetedAxis
        }
        context.coordinator.touchHeightThreshold = touchHeightThreshold
        
        DispatchQueue.main.async {
            if let targetView = uiView.superview {
                let newLayer = targetView.superview?.layer ?? targetView.layer
                if context.coordinator.targetLayer !== newLayer {
                    // Reset any in-flight transform/shadow on the departing layer
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    context.coordinator.targetLayer?.transform = CATransform3DIdentity
                    context.coordinator.targetLayer?.shadowOpacity = 0
                    CATransaction.commit()
                    context.coordinator.targetLayer = newLayer
                }
            }
        }
    }
    
    func makeCoordinator() -> Coordinator {
        Coordinator()
    }
    
    class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var gestureAction: ((UIPanGestureRecognizer, CALayer) -> Void)?
        weak var targetLayer: CALayer?
        var touchHeightThreshold: CGFloat?
        
        @objc func handlePan(_ sender: UIPanGestureRecognizer) {
            guard let targetLayer = targetLayer, let action = gestureAction else { return }
            action(sender, targetLayer)
            // Break the closure retain chain once the gesture is fully resolved
            if sender.state == .ended || sender.state == .cancelled {
                gestureAction = nil
            }
        }
        
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let threshold = touchHeightThreshold else { return true }
            let location = touch.location(in: gestureRecognizer.view)
            return location.y <= threshold
        }
        
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            if otherGestureRecognizer is UIPanGestureRecognizer {
                return false
            }
            return true
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? AxisLockedPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: pan.view)
            
            if pan.targetedAxis == .vertical {
                return abs(velocity.y) > abs(velocity.x)
            } else {
                return abs(velocity.x) > abs(velocity.y)
            }
        }
    }
}

extension View {
    /// Bypasses the SwiftUI layout engine during drag gestures by mutating the backing CALayer directly.
    public func bypassRenderingEngineDrag(
        targetedAxis: AxisLockedPanGestureRecognizer.AxisLock = .vertical,
        touchHeightThreshold: CGFloat? = nil,
        onDragChanged: @escaping (CGPoint) -> Void,
        onDragEnded: @escaping (CGPoint) -> Void
    ) -> some View {
        self.modifier(
            CALayerDirectTransformModifier(
                targetedAxis: targetedAxis,
                touchHeightThreshold: touchHeightThreshold
            ) { gesture, layer in
                let translation = gesture.translation(in: gesture.view)
                
                switch gesture.state {
                case .began:
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    layer.shadowOpacity = 0.35
                    layer.shadowRadius = 8.0
                    layer.shadowOffset = CGSize(width: 0, height: 4)
                    CATransaction.commit()
                    
                case .changed:
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    if targetedAxis == .vertical {
                        layer.transform = CATransform3DMakeTranslation(0, translation.y, 0)
                    } else if targetedAxis == .horizontal {
                        layer.transform = CATransform3DMakeTranslation(translation.x, 0, 0)
                    } else {
                        layer.transform = CATransform3DMakeTranslation(translation.x, translation.y, 0)
                    }
                    CATransaction.commit()
                    onDragChanged(translation)
                    
                case .ended, .cancelled:
                    // Reset the layer transform smoothly using a CATransaction block
                    CATransaction.begin()
                    CATransaction.setAnimationDuration(0.3)
                    CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
                    layer.transform = CATransform3DIdentity
                    layer.shadowOpacity = 0.0
                    CATransaction.commit()
                    
                    onDragEnded(translation)
                    
                default:
                    break
                }
            }
        )
    }
}
#else
public enum AxisLockedPanGestureRecognizer {
    public enum AxisLock {
        case vertical
        case horizontal
    }
}

extension View {
    public func bypassRenderingEngineDrag(
        targetedAxis: AxisLockedPanGestureRecognizer.AxisLock = .vertical,
        touchHeightThreshold: CGFloat? = nil,
        onDragChanged: @escaping (CGPoint) -> Void,
        onDragEnded: @escaping (CGPoint) -> Void
    ) -> some View {
        self
    }
}
#endif
