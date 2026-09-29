import SwiftUI

struct ScheduleBlockView: View {
    let block: ScheduleBlock
    let groupName: String
    let width: CGFloat
    let colWidth: CGFloat
    let onToggleCompletion: () -> Void
    let onLongPress: () -> Void

    var isEditing: Bool = false
    var editState: BlockEditState = .idle
    
    let onDragEnded: (Int) -> Void
    let onResizeEnded: (Int) -> Void

    @GestureState private var dragTranslation: CGFloat = 0.0
    @GestureState private var resizeTranslation: CGFloat = 0.0

    @GestureState private var isDragging: Bool = false
    @GestureState private var isResizing: Bool = false
    @State private var lastSnapMinute: Int?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var charcoalWalnut: Color {
        Color(red: 44/255, green: 40/255, blue: 37/255)
    }

    private var isLightMode: Bool {
        colorScheme != .dark
    }

    private var primaryInk: Color {
        isLightMode ? Color.inkPrimary : Color.warmAlabaster
    }

    private var secondaryInk: Color {
        isLightMode ? Color.inkSecondary : Color.white.opacity(0.6)
    }

    private var cardFillColor: Color {
        if block.isGhost { return .clear }
        return block.isCompleted ? Color.surfaceMuted : Color.surfaceElevated
    }

    private var cardTintColor: Color {
        PaperTheme.color(for: block.palette, isLight: isLightMode)
    }

    private var cardBorderColor: Color {
        PaperTheme.line
    }

    private var checkboxStrokeColor: Color {
        isLightMode ? charcoalWalnut.opacity(0.3) : Color.white.opacity(0.18)
    }

    private var checkboxFillColor: Color {
        isLightMode ? charcoalWalnut.opacity(0.6) : Color.white.opacity(0.45)
    }

    private var checkmarkColor: Color {
        isLightMode ? .white : Color.warmAlabaster
    }

    private var liveDurationString: String? {
        let isLifted = isEditing && editState == .lifted
        guard isLifted else { return nil }
        
        if isResizing {
            let baseHeight = ScheduleTimelineLayoutMetrics.height(forDurationMinutes: block.interval.durationInMinutes)
            let activeHeight = max(ScheduleTimelineLayoutMetrics.fifteenMinPoints, baseHeight + resizeTranslation)
            let rawDurationMinutes = ScheduleTimelineLayoutMetrics.minute(forYOffset: activeHeight)
            let roundedDurationMinutes = max(15, (rawDurationMinutes / 15) * 15)
            let hours = roundedDurationMinutes / 60
            let minutes = roundedDurationMinutes % 60
            if hours > 0 && minutes > 0 {
                return "\(hours)h \(minutes)m"
            } else if hours > 0 {
                return "\(hours)h"
            } else {
                return "\(minutes)m"
            }
        } else if isDragging {
            let durationMinutes = block.interval.durationInMinutes
            let hours = durationMinutes / 60
            let minutes = durationMinutes % 60
            if hours > 0 && minutes > 0 {
                return "\(hours)h \(minutes)m"
            } else if hours > 0 {
                return "\(hours)h"
            } else {
                return "\(minutes)m"
            }
        }
        return nil
    }

    private var startTimeLabel: String {
        String(format: "%02d:%02d", block.interval.startHour, block.interval.startMinute)
    }

    var body: some View {
        let isLifted = isEditing && editState == .lifted
        let isPressed = isEditing && editState == .pressing
        let scale = isPressed ? 0.96 : (isLifted ? 1.03 : 1.0)
        let shadowRadius: CGFloat = isLifted ? 6 : 0
        let shadowY: CGFloat = isLifted ? 3 : 0
        let paletteColor = cardTintColor
        
        let startMinute = (block.interval.startHour * 60) + block.interval.startMinute
        let durationMinutes = block.interval.durationInMinutes
        
        let baseHeight = ScheduleTimelineLayoutMetrics.height(forDurationMinutes: durationMinutes)
        let baseOffset = ScheduleTimelineLayoutMetrics.yOffset(forStartMinute: startMinute)
        
        let activeHeight = max(ScheduleTimelineLayoutMetrics.fifteenMinPoints, baseHeight + resizeTranslation)
        let blockYOffset = baseOffset + dragTranslation
        
        Group {
            if activeHeight < 58 {
                // Time is the minimum useful detail for very short cards.
                Text(startTimeLabel)
                    .font(.organicMono(width < 62.0 ? 9 : 10, weight: .bold))
                    .foregroundStyle(secondaryInk)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    // Task name — top element
                    let isNarrow = width < colWidth
                    let lineLimit = (isNarrow && activeHeight >= 36.0) ? 2 : 1
                    Text(block.title)
                        .font(.editorialSans(14, weight: .semibold))
                        .foregroundStyle(primaryInk)
                        .strikethrough(block.isCompleted)
                        .lineLimit(lineLimit)
                        .minimumScaleFactor(0.8)
                        .truncationMode(.tail)

                    HStack(spacing: 4) {
                        // The project tag yields before the time label as cards narrow.
                        if width >= 120.0 {
                            Button {
                                HapticFeedbackEngine.shared.checkboxToggle()
                                onToggleCompletion()
                            } label: {
                                ZStack {
                                    Circle()
                                        .stroke(checkboxStrokeColor, lineWidth: 1.5)
                                        .frame(width: 18, height: 18)

                                    if block.isCompleted {
                                        Circle()
                                            .fill(checkboxFillColor)
                                            .frame(width: 11, height: 11)
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 8, weight: .bold))
                                            .foregroundColor(checkmarkColor)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .minimumTouchTarget()
                        }

                        Text(startTimeLabel)
                            .font(.organicMono(width < 62.0 ? 9 : 10, weight: .bold))
                            .foregroundStyle(secondaryInk)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .layoutPriority(1)

                        if width >= 160.0 {
                            Text(groupName)
                                .font(.editorialSans(12))
                                .foregroundStyle(secondaryInk)
                                .strikethrough(block.isCompleted)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, width < 60.0 ? 5 : 10)
        .padding(.vertical, activeHeight < 58 ? 4 : 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(cardFillColor)
                    .padding(.bottom, 1)

                if !block.isGhost {
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(cardTintColor)
                        .frame(width: 3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 2)
                        .padding(.vertical, 4)
                }
            }
        )
        .overlay {
            if block.isGhost {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(
                        charcoalWalnut.opacity(0.4),
                        style: StrokeStyle(lineWidth: 1.0, lineCap: .round, lineJoin: .miter, miterLimit: 10, dash: [4, 3], dashPhase: 0)
                    )
                    .padding(.bottom, 1)
            } else {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(cardBorderColor, lineWidth: 0.5)
                    .padding(.bottom, 1)
            }
        }
        .overlay(alignment: .top) {
            if isLifted {
                Capsule()
                    .fill(paletteColor.opacity(0.7))
                    .frame(width: 24, height: 6)
                    .padding(.top, 4)
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .bottom) {
            if isLifted {
                Capsule()
                    .fill(paletteColor.opacity(0.7))
                    .frame(width: 24, height: 6)
                    .padding(.bottom, 4)
                    .contentShape(Rectangle())
                    .highPriorityGesture(
                        DragGesture(minimumDistance: TimelineGestureArbitrator.activationDistance, coordinateSpace: .named("TimelineCanvas"))
                            .updating($resizeTranslation) { value, state, _ in
                                state = value.translation.height
                            }
                            .updating($isResizing) { _, state, _ in state = true }
                            .onChanged { value in
                                emitSnapFeedback(for: baseHeight + value.translation.height)
                            }
                            .onEnded { value in
                                lastSnapMinute = nil
                                let finalHeight = baseHeight + value.translation.height
                                let clampedHeight = max(ScheduleTimelineLayoutMetrics.fifteenMinPoints, finalHeight)
                                let snappedHeight = round(clampedHeight / ScheduleTimelineLayoutMetrics.fifteenMinPoints) * ScheduleTimelineLayoutMetrics.fifteenMinPoints
                                let rawDuration = ScheduleTimelineLayoutMetrics.minute(forYOffset: snappedHeight)
                                
                                let finalSnappedDuration = max(15, min(1440 - startMinute, rawDuration))
                                onResizeEnded(finalSnappedDuration)
                            }
                    )
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .topTrailing) {
            if let liveDuration = liveDurationString {
                Text(liveDuration)
                    .font(.editorialSans(10, weight: .bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(colorScheme == .dark ? Color.black.opacity(0.68) : charcoalWalnut.opacity(0.85))
                    .foregroundColor(Color.warmAlabaster)
                    .cornerRadius(4)
                    .offset(x: -8, y: 8)
                    .transition(.opacity)
            }
        }
        .conditionalGesture(
            DragGesture(minimumDistance: TimelineGestureArbitrator.activationDistance, coordinateSpace: .named("TimelineCanvas"))
                .updating($dragTranslation) { value, state, _ in
                    state = value.translation.height
                }
                .updating($isDragging) { _, state, _ in state = true }
                .onChanged { value in
                    guard TimelineGestureArbitrator.isVerticalDrag(value.translation) else { return }
                    emitSnapFeedback(for: baseOffset + value.translation.height)
                }
                .onEnded { value in
                    lastSnapMinute = nil
                    guard TimelineGestureArbitrator.isVerticalDrag(value.translation) else { return }
                    let finalY = baseOffset + value.translation.height
                    let snappedY = round(finalY / ScheduleTimelineLayoutMetrics.fifteenMinPoints) * ScheduleTimelineLayoutMetrics.fifteenMinPoints
                    let rawStartMinute = ScheduleTimelineLayoutMetrics.minute(forYOffset: snappedY)
                    
                    let clampedStartMinute = max(0, min(1440 - durationMinutes, rawStartMinute))
                    onDragEnded(clampedStartMinute)
                }
            , isActive: isLifted
        )
        .frame(height: activeHeight, alignment: .topLeading)
        .offset(y: blockYOffset - baseOffset)
        .animation(.none, value: activeHeight)
        .animation(.none, value: blockYOffset)
        .scaleEffect(scale)
        // Flatten the card's text, overlays, and accent stripe before its dynamic lift shadow.
        .compositingGroup()
        .shadow(color: Color.black.opacity(isLifted ? 0.12 : 0), radius: shadowRadius, x: 0, y: shadowY)
        .opacity(block.isCompleted ? 0.60 : 1.0)
        .geometryGroup()
        .contentShape(Rectangle())
        .onChange(of: isDragging) { _, dragging in
            if !dragging { lastSnapMinute = nil }
        }
        .onChange(of: isResizing) { _, resizing in
            if !resizing { lastSnapMinute = nil }
        }
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.2, maximumDistance: TimelineGestureArbitrator.activationDistance)
                .onEnded { _ in
                    HapticFeedbackEngine.shared.drawerLift()
                    onLongPress()
                }
        )
    }

    private func emitSnapFeedback(for yOffset: CGFloat) {
        let minute = TimelineGestureArbitrator.snappedMinute(for: yOffset)
        guard minute != lastSnapMinute else { return }
        lastSnapMinute = minute
        HapticFeedbackEngine.shared.timelineSnap()
    }
}

fileprivate extension View {
    @ViewBuilder
    func conditionalGesture<T: Gesture>(_ gesture: T, isActive: Bool) -> some View {
        if isActive {
            self.simultaneousGesture(gesture)
        } else {
            self
        }
    }
}
