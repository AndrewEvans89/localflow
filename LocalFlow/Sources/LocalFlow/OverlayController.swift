import AppKit
import Combine
import SwiftUI

/// Owns the floating, click-through overlay panel that hosts NotchIslandView.
/// Shown while recording/processing, hidden otherwise. The panel sits above
/// the menu bar, joins every Space (including full-screen apps), and never
/// steals focus from the app being dictated into.
@MainActor
final class OverlayController {
    private let appState: AppState
    private var panel: NSPanel?
    private var cancellable: AnyCancellable?
    private var hideWorkItem: DispatchWorkItem?

    init(appState: AppState) {
        self.appState = appState
        cancellable = appState.$phase
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] phase in
                self?.phaseChanged(phase)
            }
    }

    private func phaseChanged(_ phase: AppState.Phase) {
        switch phase {
        case .recording, .processing:
            hideWorkItem?.cancel()
            hideWorkItem = nil
            show()
        case .idle, .disabled:
            // Let the island's slide-out animation play before ordering out.
            hideWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.panel?.orderOut(nil)
            }
            hideWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
        }
    }

    private func show() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let geometry = Self.islandGeometry(for: screen)

        let panel = self.panel ?? Self.makePanel()
        self.panel = panel

        panel.setFrame(geometry.frame, display: true)
        panel.contentView = NSHostingView(rootView: NotchIslandView(
            state: appState,
            stripHeight: geometry.stripHeight,
            topInset: geometry.topInset,
            topRadius: geometry.topRadius,
            bottomRadius: geometry.bottomRadius
        ))
        panel.orderFrontRegardless()
    }

    // MARK: - Geometry

    struct IslandGeometry {
        let frame: NSRect
        let stripHeight: CGFloat
        let topInset: CGFloat
        let topRadius: CGFloat
        let bottomRadius: CGFloat
    }

    /// On a notched screen the island wraps the notch: same top edge as the
    /// screen, slightly wider than the notch, extending 34 pt below it — so it
    /// reads as the notch "growing". Elsewhere it's a floating pill just
    /// below the menu bar.
    static func islandGeometry(for screen: NSScreen) -> IslandGeometry {
        let safeTop = screen.safeAreaInsets.top
        if safeTop > 0,
           let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea {
            let notchWidth = screen.frame.width - left.width - right.width
            let strip: CGFloat = 34
            let width = notchWidth + 56
            let height = safeTop + strip
            let frame = NSRect(
                x: screen.frame.midX - width / 2,
                y: screen.frame.maxY - height,
                width: width,
                height: height
            )
            return IslandGeometry(frame: frame, stripHeight: strip, topInset: safeTop,
                                  topRadius: 0, bottomRadius: 16)
        } else {
            let width: CGFloat = 240
            let height: CGFloat = 38
            let frame = NSRect(
                x: screen.frame.midX - width / 2,
                y: screen.visibleFrame.maxY - height - 6,
                width: width,
                height: height
            )
            return IslandGeometry(frame: frame, stripHeight: height, topInset: 0,
                                  topRadius: 12, bottomRadius: 12)
        }
    }

    private static func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .screenSaver // above the menu bar, so it can hug the notch
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false // the island draws its own shadow
        panel.ignoresMouseEvents = true // fully click-through
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        return panel
    }
}
