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

    @State private var isDragging: Bool = false
    @State private var isResizing: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var pressedCotton: Color {
        Color(red: 250/255, green: 248/255, blue: 245/255)
    }

    private var charcoalWalnut: Color {
        Color(red: 44/255, green: 40/255, blue: 37/255)
    }
    
    private var darkPaper: Color { Color(red: 28/255, green: 28/255, blue: 30/255) }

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
        return isLightMode ? paletteTint(for: block.palette, isLight: true) : darkPaper
    }

    private var cardTintOverlayColor: Color {
        paletteTint(for: block.palette, isLight: false)
    }

    private var cardBorderColor: Color {
        isLightMode ? charcoalWalnut.opacity(0.12) : Color.white.opacity(0.10)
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

    private func paletteTint(for palette: ProjectPalette, isLight: Bool) -> Color {
        switch palette {
        case .matcha:
            return isLight ? Color(red: 235/255, green: 243/255, blue: 235/255) : Color(red: 114/255, green: 141/255, blue: 114/255)
        case .terracotta:
            return isLight ? Color(red: 247/255, green: 235/255, blue: 230/255) : Color(red: 160/255, green: 120/255, blue: 104/255)
        case .slate:
            return isLight ? Color(red: 235/255, green: 240/255, blue: 245/255) : Color(red: 108/255, green: 124/255, blue: 140/255)
        case .warmSand:
            return isLight ? Color(red: 247/255, green: 242/255, blue: 235/255) : Color(red: 158/255, green: 146/255, blue: 128/255)
        case .dustyRose:
            return isLight ? Color(red: 247/255, green: 235/255, blue: 238/255) : Color(red: 153/255, green: 114/255, blue: 126/255)
        case .indigoIris:
            return isLight ? Color(red: 238/255, green: 235/255, blue: 247/255) : Color(red: 110/255, green: 108/255, blue: 150/255)
        case .none:
            return isLight ? pressedCotton : .white
        }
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

    var body: some View {
        let isLifted = isEditing && editState == .lifted
        let scale = isLifted ? 1.03 : 1.0
        let shadowRadius: CGFloat = isLifted ? 6 : 0
        let shadowY: CGFloat = isLifted ? 3 : 0
        let paletteColor = PaperTheme.color(for: block.palette, isLight: colorScheme != .dark)
        
        let startMinute = (block.interval.startHour * 60) + block.interval.startMinute
        let durationMinutes = block.interval.durationInMinutes
        
        let baseHeight = ScheduleTimelineLayoutMetrics.height(forDurationMinutes: durationMinutes)
        let baseOffset = ScheduleTimelineLayoutMetrics.yOffset(forStartMinute: startMinute)
        
        let activeHeight = max(ScheduleTimelineLayoutMetrics.fifteenMinPoints, baseHeight + resizeTranslation)
        let blockYOffset = baseOffset + dragTranslation
        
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
            
            // HBox row — directly below the task name, tight spacing (~4px gap)
            HStack(spacing: 4) {
                // Checkbox on the left
                Button(action: onToggleCompletion) {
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
                .frame(width: 18, height: 18)
                
                // Group name to the right of the checkbox
                if width >= 60.0 {
                    Text(groupName)
                        .font(.editorialSans(12))
                        .foregroundStyle(secondaryInk)
                        .strikethrough(block.isCompleted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
        .padding(.horizontal, width < 60.0 ? 5 : 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(cardFillColor)
                    .padding(.bottom, 1)
                if colorScheme == .dark && !block.isGhost {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(cardTintOverlayColor.opacity(0.14))
                        .padding(.bottom, 1)
                }
            }
        )
        .overlay {
            if block.isGhost {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(
                        charcoalWalnut.opacity(0.4),
                        style: StrokeStyle(lineWidth: 1.0, lineCap: .round, lineJoin: .miter, miterLimit: 10, dash: [4, 3], dashPhase: 0)
                    )
                    .padding(.bottom, 1)
            } else {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(cardBorderColor, lineWidth: 0.5)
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
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named("TimelineCanvas"))
                            .updating($resizeTranslation) { value, state, _ in
                                state = value.translation.height
                            }
                            .onChanged { _ in
                                if !isResizing {
                                    isResizing = true
                                }
                            }
                            .onEnded { value in
                                isResizing = false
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
            DragGesture(minimumDistance: 0, coordinateSpace: .named("TimelineCanvas"))
                .updating($dragTranslation) { value, state, _ in
                    state = value.translation.height
                }
                .onChanged { _ in
                    if !isDragging {
                        isDragging = true
                    }
                }
                .onEnded { value in
                    isDragging = false
                    let finalY = baseOffset + value.translation.height
                    let snappedY = round(finalY / ScheduleTimelineLayoutMetrics.fifteenMinPoints) * ScheduleTimelineLayoutMetrics.fifteenMinPoints
                    let rawStartMinute = ScheduleTimelineLayoutMetrics.minute(forYOffset: snappedY)
                    
                    let clampedStartMinute = max(0, min(1440 - durationMinutes, rawStartMinute))
                    onDragEnded(clampedStartMinute)
                }
            , isActive: isLifted
        )
        .frame(height: activeHeight)
        .offset(y: blockYOffset - baseOffset)
        .animation(.none, value: activeHeight)
        .animation(.none, value: blockYOffset)
        .scaleEffect(scale)
        .shadow(color: Color.black.opacity(isLifted ? 0.12 : 0), radius: shadowRadius, x: 0, y: shadowY)
        .animation(PaperMotion.animation(.spring(response: 0.35, dampingFraction: 0.8), reduceMotion: reduceMotion), value: editState)
        .opacity(block.isCompleted ? 0.60 : 1.0)
        .geometryGroup()
        .contentShape(Rectangle())
        .highPriorityGesture(
            LongPressGesture(minimumDuration: 0.3)
                .onEnded { _ in
                    #if os(iOS)
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    #endif
                    onLongPress()
                }
        )
    }
}

fileprivate extension View {
    @ViewBuilder
    func conditionalGesture<T: Gesture>(_ gesture: T, isActive: Bool) -> some View {
        if isActive {
            self.gesture(gesture)
        } else {
            self
        }
    }
}
