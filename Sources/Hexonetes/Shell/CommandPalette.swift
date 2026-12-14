import HexoKit
import SwiftUI

/// Quick Open (⌘K): jump to pages, kinds, contexts, namespaces and any resource that is already loaded.
struct CommandPalette: View {
    @Environment(AppState.self) private var state
    @Environment(\.theme) private var theme
    @ViewState private var query = ""
    @ViewState private var highlighted = 0
    @FocusState private var focused: Bool

    struct Item: Identifiable {
        let id: String
        let title: String
        var subtitle = ""
        let symbol: String
        let section: String
        let action: () -> Void
    }

    var body: some View {
        let items = results
        ZStack(alignment: .top) {
            Color.black.opacity(0.25)
                .ignoresSafeArea()
                .onTapGesture { close() }
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Go to a page, kind, context, namespace or resource", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 15))
                        .focused($focused)
                        .onSubmit { run(items) }
                        .onKeyPress(.downArrow) {
                            highlighted = min(highlighted + 1, max(items.count - 1, 0))
                            return .handled
                        }
                        .onKeyPress(.upArrow) {
                            highlighted = max(highlighted - 1, 0)
                            return .handled
                        }
                        .onKeyPress(.escape) {
                            close()
                            return .handled
                        }
                }
                .padding(.horizontal, 14)
                .frame(height: 46)
                Hairline()
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 1) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                                if index == 0 || items[index - 1].section != item.section {
                                    SectionLabel(item.section).padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 2)
                                }
                                row(item, selected: index == highlighted)
                                    .id(index)
                                    .onTapGesture {
                                        highlighted = index
                                        run(items)
                                    }
                            }
                            if items.isEmpty {
                                Text("No matches").font(.hxBody).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(24)
                            }
                        }
                        .padding(6)
                    }
                    .onChange(of: highlighted) { proxy.scrollTo(highlighted) }
                }
                .frame(maxHeight: 400)
            }
            .frame(width: 600)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(theme.stroke, lineWidth: 1))
            .shadow(color: .black.opacity(0.3), radius: 30, y: 12)
            .padding(.top, 90)
        }
        .onAppear { focused = true }
        .onChange(of: query) { highlighted = 0 }
        .onExitCommand { close() }
    }

    private func row(_ item: Item, selected: Bool) -> some View {
        HStack(spacing: 9) {
            Image(systemName: item.symbol).font(.system(size: 12)).foregroundStyle(selected ? theme.accent : .secondary).frame(width: 18)
            Text(item.title).font(.system(size: 13)).lineLimit(1)
            Text(item.subtitle).font(.hxCaption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            if selected {
                Image(systemName: "return").font(.system(size: 10, weight: .medium)).foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(selected ? theme.accent.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .contentShape(Rectangle())
    }

    private func close() {
        state.showCommandPalette = false
    }

    private func run(_ items: [Item]) {
        guard highlighted < items.count else { return }
        let item = items[highlighted]
        close()
        item.action()
    }

    private var results: [Item] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        func matches(_ item: Item) -> Bool {
            needle.isEmpty || item.title.lowercased().contains(needle) || item.subtitle.lowercased().contains(needle)
        }
        func ranked(_ items: [Item]) -> [Item] {
            guard !needle.isEmpty else { return items }
            return items.filter(matches).sorted { lhs, rhs in
                let l = lhs.title.lowercased().hasPrefix(needle)
                let r = rhs.title.lowercased().hasPrefix(needle)
                return l && !r
            }
        }

        var pages: [NavigationItem] = [.clusters, .templates, .portForwards, .activity, .virtualMachines, .docker, .appleContainers, .containerd, .helmCharts, .terraform, .ansible, .imageRegistries, .modelRegistries]
        var kinds: [Item] = []
        var namespaces: [Item] = []
        var resources: [Item] = []
        var actions: [Item] = []

        if let session = state.session, session.state.isConnected {
            pages = [.overview, .monitoring, .capacity, .insights, .alerts, .helm] + pages
            let builtIn = ResourceCategory.builtIn.flatMap(\.kinds)
            let builtInIDs = Set(builtIn.map(\.id))
            let custom = (session.discovery?.customGroups ?? []).flatMap(\.kinds).filter { !builtInIDs.contains($0.id) }
            kinds = (builtIn + custom).filter { kind in
                needle.isEmpty || kind.kind.lowercased().contains(needle) || kind.plural.contains(needle) || kind.shortNames.contains(needle)
            }.map { kind in
                Item(id: "kind:\(kind.id)", title: kind.pluralTitle, subtitle: kind.apiVersion, symbol: kind.symbol, section: "Resources") { state.navigation = .resource(kind) }
            }
            namespaces = ranked((session.canListNamespaces ? [Item(id: "ns:*", title: "All namespaces", symbol: "square.dashed", section: "Namespaces") { session.namespace = nil }] : []) + session.namespaces.map { name in
                Item(id: "ns:\(name)", title: name, subtitle: "namespace", symbol: "square.dashed", section: "Namespaces") { session.namespace = name }
            })
            if needle.isEmpty { namespaces = [] }
            if needle.count >= 2 {
                search: for feed in session.store.loadedFeeds {
                    for object in feed.snapshot.values where object.name.lowercased().contains(needle) {
                        let kind = feed.kind
                        let id = "obj:\(kind.id):\(object.id)"
                        if resources.contains(where: { $0.id == id }) { continue }
                        resources.append(Item(id: id, title: object.name, subtitle: "\(kind.kind)\(object.namespace.map { " · \($0)" } ?? "")", symbol: kind.symbol, section: "Loaded Objects") {
                            if kind.namespaced, let current = session.namespace, object.namespace != current { session.namespace = object.namespace }
                            state.reveal(kind: kind, objectID: object.id)
                        })
                        if resources.count >= 30 { break search }
                    }
                }
                resources.sort { $0.title.count < $1.title.count }
            }
            actions.append(Item(id: "act:create", title: "Create Resource from YAML…", symbol: "plus", section: "Actions") { state.showCreateResource = true })
            actions.append(Item(id: "act:reconnect", title: "Reconnect to \(session.profile.displayName)", symbol: "arrow.triangle.2.circlepath", section: "Actions") { Task { await session.reconnect() } })
        }

        let pageItems = ranked(pages.map { page in
            Item(id: "page:\(page.title)", title: page.title, symbol: page.symbol, section: "Pages") { state.navigation = page }
        })
        let contexts = ranked(state.profiles.filter { $0.id != state.selectedProfileID }.map { profile in
            Item(id: "ctx:\(profile.id)", title: profile.displayName, subtitle: profile.server, symbol: "square.stack.3d.up", section: "Switch Context") { state.select(profileID: profile.id) }
        })
        let templates = needle.count < 2 ? [] : state.templateStore.all.filter { $0.name.lowercased().contains(needle) || $0.tags.contains { $0.lowercased().contains(needle) } }.prefix(8).map { template in
            Item(id: "tpl:\(template.id)", title: template.name, subtitle: template.summary, symbol: template.symbol, section: "Templates") { state.launchTemplate(id: template.id, values: [:]) }
        }

        if needle.isEmpty {
            return Array(pageItems.prefix(8)) + Array(kinds.prefix(8)) + Array(contexts.prefix(6)) + actions
        }
        return Array(resources) + kinds + pageItems + namespaces + contexts + Array(templates) + ranked(actions)
    }
}
