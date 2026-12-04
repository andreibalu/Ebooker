//
//  SwipeToDeleteRow.swift
//  Pageless
//
//  Swipe left on a card row to reveal a red trash button, the way Mail and Messages rows work,
//  for rows that live in a `ScrollView` card rather than a `List` (docs/ios/system-surfaces.md).
//

import SwiftUI
import UIKit

/// Wraps a row so a horizontal swipe reveals a trash button. The pan only begins when the finger
/// moves mostly sideways past UIKit's ~10 pt slop, so the scroll view keeps vertical drags. The
/// row tracks the finger 1:1, rubber-bands past the button, and settles on a critically damped
/// spring that starts from the finger's velocity, so a swipe can be caught and reversed mid-way.
/// A full swipe asks for confirmation; nothing here deletes on its own. The context menu offers
/// the same action; the caller puts the VoiceOver action on its row element.
struct SwipeToDeleteRow<Content: View>: View {
    let id: String
    /// Only one row of a page is open at a time.
    @Binding var openRowID: String?
    var isEnabled: Bool = true
    let actionName: String
    let deleteIdentifier: String
    let onDelete: () -> Void
    @ViewBuilder var content: Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var offset: CGFloat = 0
    /// The offset when the current drag began.
    @State private var dragStart: CGFloat?
    @State private var rowWidth: CGFloat = 320
    @State private var didCrossFullSwipe = false

    private var revealWidth: CGFloat { dynamicTypeSize.isAccessibilitySize ? 104 : 84 }
    /// Past this much travel, letting go asks to delete.
    private var fullSwipeWidth: CGFloat { max(revealWidth * 2, rowWidth * 0.6) }
    private var isOpen: Bool { openRowID == id }

    var body: some View {
        ZStack(alignment: .trailing) {
            if offset < 0 {
                trashButton
            }
            content
                // A plain rectangle: a bare `.background(Color)` takes the card's rounded
                // container shape and draws each row as a tile of its own.
                .background { Rectangle().fill(Color.cardWhite) }
                .offset(x: offset)
                .overlay {
                    // While open, a tap on the row closes it instead of acting on the row.
                    if isOpen {
                        Color.clear
                            .contentShape(Rectangle())
                            .offset(x: offset)
                            .onTapGesture { close(velocity: 0) }
                            .accessibilityHidden(true)
                    }
                }
        }
        .clipped()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { rowWidth = $0 }
        .gesture(
            HorizontalPanGesture(
                isEnabled: isEnabled,
                isOpen: isOpen,
                onChange: dragChanged,
                onEnd: dragEnded,
                onCancel: dragCancelled
            )
        )
        .onChange(of: openRowID) { _, newValue in
            if newValue != id, offset != 0 { settle(to: 0, velocity: 0) }
        }
        .onChange(of: isEnabled) { _, enabled in
            if !enabled { close(velocity: 0) }
        }
        .contentShape(.contextMenuPreview, Rectangle())
        .contextMenu {
            if isEnabled {
                Button(actionName, systemImage: "trash", role: .destructive) { onDelete() }
            }
        }
    }

    private var trashButton: some View {
        Button {
            onDelete()
        } label: {
            Image(systemName: "trash.fill")
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { Rectangle().fill(Color(UIColor.systemRed)) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(width: max(-offset, 0))
        .accessibilityLabel(actionName)
        .accessibilityIdentifier(deleteIdentifier)
        .accessibilityHidden(!isOpen)
    }

    // MARK: - Drag

    private func dragChanged(_ translation: CGFloat) {
        let start = dragStart ?? offset
        if dragStart == nil {
            dragStart = start
            if openRowID != id { openRowID = id }
        }
        let raw = start + translation
        offset = rubberBanded(raw)
        let crossed = -raw >= fullSwipeWidth
        if crossed != didCrossFullSwipe {
            didCrossFullSwipe = crossed
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
    }

    private func dragEnded(_ translation: CGFloat, _ velocity: CGFloat) {
        let start = dragStart ?? offset
        dragStart = nil
        let raw = start + translation
        let fullSwipe = didCrossFullSwipe
        didCrossFullSwipe = false
        if fullSwipe {
            settle(to: -revealWidth, velocity: velocity)
            openRowID = id
            onDelete()
            return
        }
        // The direction of the fling decides, then where the row would coast to.
        let projected = raw + velocity * 0.12
        if velocity > 300 || projected > -revealWidth / 2 {
            close(velocity: velocity)
        } else {
            settle(to: -revealWidth, velocity: velocity)
            openRowID = id
        }
    }

    /// The system took the touch (an alert, a back swipe) or the recognizer failed: put the row
    /// away. A full swipe in progress never turns into a delete.
    private func dragCancelled() {
        dragStart = nil
        didCrossFullSwipe = false
        close(velocity: 0)
    }

    private func close(velocity: CGFloat) {
        settle(to: 0, velocity: velocity)
        if openRowID == id { openRowID = nil }
    }

    /// Springs from where the row is now, carrying the finger's speed. Under Reduce Motion the
    /// row settles with a short ease instead of a spring.
    private func settle(to target: CGFloat, velocity: CGFloat) {
        let animation: Animation
        if reduceMotion {
            animation = .easeOut(duration: 0.18)
        } else {
            let distance = target - offset
            let relative = abs(distance) > 1 ? velocity / distance : 0
            animation = .interpolatingSpring(duration: 0.35, bounce: 0, initialVelocity: relative)
        }
        withAnimation(animation) { offset = target }
    }

    /// Resists past the open position and to the right of closed, never stopping hard.
    private func rubberBanded(_ raw: CGFloat) -> CGFloat {
        if raw > 0 { return Self.rubberBand(raw, dimension: rowWidth) }
        if raw < -revealWidth {
            let overshoot = -revealWidth - raw
            return -revealWidth - Self.rubberBand(overshoot, dimension: rowWidth)
        }
        return raw
    }

    static func rubberBand(_ overshoot: CGFloat, dimension: CGFloat, constant: CGFloat = 0.55) -> CGFloat {
        (overshoot * dimension * constant) / (dimension + constant * abs(overshoot))
    }
}

/// When a row's pan may begin. A closed row starts only on a leftward drag, so a rightward drag
/// from the screen edge stays with the interactive back gesture; an open row also takes a
/// rightward drag to close. Either way the drag must be mostly horizontal.
enum SwipeRowGesture {
    static func shouldBegin(translation: CGPoint, velocity: CGPoint, isOpen: Bool) -> Bool {
        // Before UIKit has any travel to report, the first velocity stands in for it. A drag with
        // only vertical travel has a zero `x`, so it falls to the velocity only when nothing moved.
        let basis = translation != .zero ? translation : velocity
        guard abs(basis.x) > abs(basis.y) * 1.2 else { return false }
        return basis.x < 0 || isOpen
    }
}

/// A pan that begins only when the finger moves mostly sideways, so a vertical drag still
/// scrolls the page. UIKit's pan waits for its own ~10 pt slop before it begins.
private struct HorizontalPanGesture: UIGestureRecognizerRepresentable {
    var isEnabled: Bool
    var isOpen: Bool
    var onChange: (CGFloat) -> Void
    var onEnd: (CGFloat, CGFloat) -> Void
    var onCancel: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        pan.maximumNumberOfTouches = 1
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        recognizer.isEnabled = isEnabled
        context.coordinator.isOpen = isOpen
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let translation = recognizer.translation(in: recognizer.view).x
        switch recognizer.state {
        case .began, .changed:
            onChange(translation)
        case .ended:
            onEnd(translation, recognizer.velocity(in: recognizer.view).x)
        case .cancelled, .failed:
            onCancel()
        default:
            break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isOpen = false

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            return SwipeRowGesture.shouldBegin(
                translation: pan.translation(in: pan.view),
                velocity: pan.velocity(in: pan.view),
                isOpen: isOpen
            )
        }
    }
}
