import AppKit
import SwiftUI

/// Panels popped out of the notch into their own windows, for work that needs more room or has to
/// stay on screen: the meeting copilot, coding sessions, pull requests, notes.
@MainActor
final class PanelWindows {
    static let shared = PanelWindows()

    private var windows: [String: NSWindow] = [:]

    static func canDetach(_ tab: NotchTab) -> Bool {
        switch tab {
        case .home, .search, .mirror, .toggles: false
        default: true
        }
    }

    func show(_ tab: NotchTab, vm: NotchViewModel) {
        let size = CGSize(width: max(520, min(tab.preferredWidth, 1000)), height: (tab.preferredHeight ?? 250) + 70)
        let root = DetachedPanel(vm: vm, tab: tab).withServices(vm.services)
        present(id: "panel." + tab.rawValue, title: tab.title, size: size, minSize: CGSize(width: 460, height: 260), root: root)
    }

    func showTranscript(_ session: CodingSessions.Session, coding: CodingSessions) {
        let root = CodingTranscriptView(selection: session.id).environmentObject(coding)
        present(id: "coding", title: "AI Coding", size: CGSize(width: 980, height: 640), minSize: CGSize(width: 760, height: 420), root: root)
        NotificationCenter.default.post(name: .macislandSelectSession, object: session.id)
    }

    private func present<Root: View>(id: String, title: String, size: CGSize, minSize: CGSize, root: Root) {
        if let window = windows[id] {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            return
        }
        let controller = NSHostingController(rootView: root.environment(\.colorScheme, .dark))
        let window = NSWindow(contentViewController: controller)
        window.title = title
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = .black
        window.isReleasedWhenClosed = false
        window.setContentSize(size)
        window.minSize = minSize
        window.center()
        window.setFrameAutosaveName("MacIsland." + id)
        windows[id] = window
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.windows[id] = nil }
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}

/// A notch panel in its own window: the same view, on black, with room to breathe.
private struct DetachedPanel: View {
    @ObservedObject var vm: NotchViewModel
    let tab: NotchTab

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: tab.symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                Text(tab.title).font(.system(size: 17, weight: .semibold))
            }
            PanelContent(vm: vm, tab: tab)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, 20)
        .padding(.top, 34)
        .padding(.bottom, 18)
        .foregroundStyle(.white)
        .frame(minWidth: 460, minHeight: 240)
        .background(Color.black)
    }
}

extension Notification.Name {
    static let macislandSelectSession = Notification.Name("macislandSelectSession")
}
