#if os(macOS)
import AppKit
import Combine
import SwiftUI

struct NotchVolumeControl: View {
    @State private var volume = SystemOutputVolume.current()?.value
    private let refresh = Timer.publish(every: 0.35, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: (volume ?? 0) == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: 11, weight: .medium))
                .frame(width: 17)
                .accessibilityHidden(true)
            VolumeSlider(volume: $volume)
                .frame(width: 86, height: 20)
        }
        .foregroundStyle(.secondary)
        .opacity(volume == nil ? 0.5 : 1)
        .onReceive(refresh) { _ in
            let updated = SystemOutputVolume.current()?.value
            if volume != updated { volume = updated }
        }
    }
}

private struct VolumeSlider: NSViewRepresentable {
    @Binding var volume: Float32?

    func makeNSView(context: Context) -> SliderView {
        let slider = SliderView(frame: .zero)
        slider.minValue = 0
        slider.maxValue = 1
        slider.controlSize = .small
        slider.isContinuous = true
        slider.setAccessibilityLabel(String(localized: "系统音量"))
        return slider
    }

    func updateNSView(_ slider: SliderView, context: Context) {
        slider.volume = $volume
        slider.isEnabled = volume != nil
        if slider.floatValue != volume ?? 0 { slider.floatValue = volume ?? 0 }
    }
}

private final class SliderView: NSSlider {
    var volume: Binding<Float32?>?
    private var hoverTrackingArea: NSTrackingArea?
    private var isHovering = false
    private var isDraggingVolume = false
    private var showsThumb = false
    private var thumbFade: Task<Void, Never>?

    override init(frame: NSRect) {
        super.init(frame: frame)
        cell = VolumeSliderCell()
        target = self
        action = #selector(changeVolume)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeAlways, .mouseEnteredAndExited],
                                  owner: self, userInfo: nil)
        hoverTrackingArea = area
        addTrackingArea(area)
        updateHover()
    }

    override func mouseEntered(with event: NSEvent) {
        isHovering = true
        updateThumb()
    }

    override func mouseExited(with event: NSEvent) {
        isHovering = false
        updateThumb()
    }

    override func mouseDown(with event: NSEvent) {
        isDraggingVolume = isEnabled
        updateThumb()
        super.mouseDown(with: event)
        isDraggingVolume = false
        updateHover()
    }

    private func updateHover() {
        isHovering = window.map { bounds.contains(convert($0.mouseLocationOutsideOfEventStream, from: nil)) } ?? false
        updateThumb()
    }

    private func updateThumb() {
        let shouldShow = isHovering || isDraggingVolume
        guard showsThumb != shouldShow, let sliderCell = cell as? VolumeSliderCell else { return }
        showsThumb = shouldShow
        thumbFade?.cancel()

        let target: CGFloat = shouldShow ? 1 : 0
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            sliderCell.thumbOpacity = target
            needsDisplay = true
            return
        }

        let initial = sliderCell.thumbOpacity
        let start = ProcessInfo.processInfo.systemUptime
        thumbFade = Task { [weak self] in
            while !Task.isCancelled, self != nil {
                let progress = min(1, (ProcessInfo.processInfo.systemUptime - start) / 0.12)
                let eased = progress * progress * (3 - 2 * progress)
                sliderCell.thumbOpacity = initial + (target - initial) * eased
                self?.needsDisplay = true
                if progress == 1 { return }
                try? await Task.sleep(for: .milliseconds(12))
            }
        }
    }

    @objc private func changeVolume() {
        guard let output = SystemOutputVolume.current() else {
            volume?.wrappedValue = nil
            return
        }
        let requested = floatValue
        let applied = output.set(requested) ? SystemOutputVolume.current()?.value ?? requested : output.value
        floatValue = applied
        volume?.wrappedValue = applied
    }

    override func scrollWheel(with event: NSEvent) {
        guard isEnabled, abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) else {
            super.scrollWheel(with: event)
            return
        }
        guard event.momentumPhase.isEmpty, let applied = SystemOutputVolume.adjust(with: event) else { return }
        floatValue = applied
        volume?.wrappedValue = applied
    }
}

private final class VolumeSliderCell: NSSliderCell {
    var thumbOpacity: CGFloat = 0

    override func drawBar(inside rect: NSRect, flipped: Bool) {
        // Keep the track independent of the window's activation and press states.
        let height: CGFloat = 6
        let rail = NSRect(x: rect.minX, y: rect.midY - height / 2, width: rect.width, height: height)
        let corner = height / 2
        NSColor(white: 1, alpha: 0.10).setFill()
        NSBezierPath(roundedRect: rail, xRadius: corner, yRadius: corner).fill()

        guard doubleValue > minValue else { return }
        let fillEnd = doubleValue >= maxValue ? rail.maxX : knobRect(flipped: flipped).midX
        let width = min(max(0, fillEnd - rail.minX), rail.width)
        let fill = NSRect(x: rail.minX, y: rail.minY, width: width, height: height)
        let fillCorner = min(corner, width / 2)
        NSColor(srgbRed: 0.75, green: 0.75, blue: 0.75, alpha: 1).setFill()
        NSBezierPath(roundedRect: fill, xRadius: fillCorner, yRadius: fillCorner).fill()
    }

    override func drawKnob(_ knobRect: NSRect) {
        guard thumbOpacity > 0, isEnabled, let context = NSGraphicsContext.current?.cgContext else { return }
        if thumbOpacity >= 1 {
            super.drawKnob(knobRect)
            return
        }
        context.saveGState()
        context.setAlpha(thumbOpacity)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        super.drawKnob(knobRect)
        context.endTransparencyLayer()
        context.restoreGState()
    }
}
#endif
