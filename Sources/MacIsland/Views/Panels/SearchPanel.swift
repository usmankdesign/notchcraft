import AppKit
import SwiftUI

/// The search field takes the notch's top row: what you type sits left of the camera, completed
/// inline with the top match and "— Open", and the app that opens it sits right of the camera.
struct SearchHeader: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var search: SpotlightSearch
    let sideWidth: CGFloat
    let cameraGap: CGFloat
    @FocusState private var focused: Bool

    private let font = Font.system(size: 19, weight: .medium)

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 8) {
                if let scope = search.scope {
                    HStack(spacing: 5) {
                        Image(nsImage: scope.icon).resizable().frame(width: 16, height: 16)
                        Text(scope.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(Capsule().fill(Theme.surfaceStrong))
                    .fixedSize()
                    .transition(.blurReplace.combined(with: .scale(0.8, anchor: .leading)))
                }
                field
            }
            .frame(width: sideWidth, alignment: .leading)
            Spacer(minLength: cameraGap)
            HStack {
                Spacer(minLength: 0)
                if let hit = search.topHit, let icon = search.opener(for: hit) {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 26, height: 26)
                        .id(hit.id)
                        .transition(.blurReplace.combined(with: .scale(0.7)))
                } else {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.secondary)
                }
            }
            .frame(width: sideWidth, alignment: .trailing)
        }
        .frame(height: max(vm.baseSize.height, 30))
        .animation(.spring(duration: 0.3, bounce: 0.3), value: search.scope)
        .animation(.spring(duration: 0.3, bounce: 0.3), value: search.topHit?.id)
        .onAppear { DispatchQueue.main.async { focused = true } }
    }

    private var field: some View {
        ZStack(alignment: .leading) {
            // The inline completion sits behind the field, lined up after the typed text.
            HStack(spacing: 0) {
                Text(search.query).opacity(0)
                Text(search.completion).foregroundStyle(Theme.tertiary)
                if search.topHit != nil, !search.query.isEmpty || search.scope != nil {
                    Text(" — Open")
                        .foregroundStyle(Theme.tertiary)
                }
            }
            .font(font)
            .lineLimit(1)
            .allowsHitTesting(false)

            TextField("", text: $search.query, prompt: Text(search.scope == nil ? "Search" : "Search \(search.scope?.name ?? "")").foregroundStyle(Theme.tertiary))
                .textFieldStyle(.plain)
                .font(font)
                .focused($focused)
                .onSubmit {
                    if search.openSelected() { vm.close() }
                }
                .onKeyPress(.downArrow) { search.move(1); return .handled }
                .onKeyPress(.upArrow) { search.move(-1); return .handled }
                .onKeyPress(.tab) { search.enterSelectedFolder(); return .handled }
                .onKeyPress(.delete) { search.leaveScope() ? .handled : .ignored }
                .onKeyPress(.return, phases: .down) { press in
                    guard press.modifiers.contains(.command) else { return .ignored }
                    if search.openSelected(reveal: true) { vm.close() }
                    return .handled
                }
        }
    }
}

/// Matching apps as chips, then files and folders with their icon, kind, size, date and folder.
struct SearchPanel: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var search: SpotlightSearch

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !search.apps.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(search.apps) { app in
                            Button {
                                search.open(app)
                                vm.close()
                            } label: {
                                HStack(spacing: 6) {
                                    Image(nsImage: app.icon).resizable().frame(width: 18, height: 18)
                                    Text(app.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                }
                                .padding(.horizontal, 11)
                                .frame(height: 30)
                                .background(Capsule().fill(Theme.surface))
                                .contentShape(Capsule())
                            }
                            .buttonStyle(PressableStyle())
                            .help("Open \(app.name)")
                        }
                    }
                }
                .scrollIndicators(.never)
                .transition(.blurReplace)
            }

            if search.rows.isEmpty {
                emptyState
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(search.rows.enumerated()), id: \.element.id) { index, result in
                                SearchRow(result: result, isSelected: index == search.selection)
                                    .id(result.id)
                                    .onTapGesture(count: 2) {
                                        search.open(result)
                                        vm.close()
                                    }
                                    .onTapGesture { search.selection = index }
                            }
                        }
                    }
                    .scrollIndicators(.never)
                    .onChange(of: search.selection) { _, index in
                        guard search.rows.indices.contains(index) else { return }
                        withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(search.rows[index].id, anchor: .center) }
                    }
                }
            }
        }
        .animation(.spring(duration: 0.3, bounce: 0.25), value: search.apps.map(\.id))
    }

    @ViewBuilder private var emptyState: some View {
        VStack(spacing: 8) {
            Spacer(minLength: 0)
            if search.isSearching {
                ProgressView().controlSize(.small)
            } else if search.query.isEmpty && search.scope == nil {
                Text("Search files, folders and apps")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.secondary)
                HStack(spacing: 14) {
                    hint("⏎", "Open")
                    hint("⌘⏎", "Show in Finder")
                    hint("tab", "Search in folder")
                    hint("esc", "Close")
                }
            } else {
                Text(search.query.isEmpty ? "This folder is empty" : "No results for “\(search.query)”")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.secondary)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
    }

    private func hint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 5) {
            KeyCap(key)
            Text(label).font(.system(size: 11)).foregroundStyle(Theme.tertiary)
        }
    }
}

struct SearchRow: View {
    let result: SpotlightSearch.Result
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: result.icon)
                .resizable()
                .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(result.name)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                HStack(spacing: 4) {
                    let subtitle = SpotlightSearch.subtitle(for: result)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                        Text("·")
                    }
                    Image(systemName: "folder").font(.system(size: 10))
                    Text(result.folder)
                }
                .font(.system(size: 11))
                .foregroundStyle(Theme.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 8)
            if isSelected {
                HStack(spacing: 6) {
                    if result.isFolder {
                        Text("Search \(result.name)").font(.system(size: 11)).foregroundStyle(Theme.tertiary).lineLimit(1)
                        KeyCap("tab")
                    } else {
                        Text("Open").font(.system(size: 11)).foregroundStyle(Theme.tertiary)
                        KeyCap("⏎")
                    }
                }
                .fixedSize()
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .fill(isSelected ? Color.white.opacity(0.12) : Color.clear)
        )
        .contentShape(Rectangle())
        .animation(.easeOut(duration: 0.12), value: isSelected)
        .draggable(result.url)
    }
}

struct KeyCap: View {
    let key: String
    init(_ key: String) { self.key = key }

    var body: some View {
        Text(key)
            .font(.system(size: 10, weight: .semibold, design: .rounded))
            .foregroundStyle(Theme.secondary)
            .padding(.horizontal, 6)
            .frame(height: 18)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Theme.surfaceStrong))
    }
}
