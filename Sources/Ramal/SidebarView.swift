import RamalCore
import SwiftUI

struct SidebarView: View {
    @Bindable var model: AppModel

    @AppStorage(Pref.clonedOnly) private var clonedOnly = false
    @AppStorage(Pref.dimUnderscore) private var dimUnderscore = true
    @State private var filter = ""
    /// Groups the user opened or closed, against their default.
    @State private var toggled: Set<String> = []

    var body: some View {
        List(selection: $model.selection) {
            Label("Overview", systemImage: "square.grid.2x2")
                .badge(model.attentionItems.count)
                .tag(SidebarItem.overview)

            if filter.isEmpty {
                Section("Repositories") {
                    ForEach(visible(model.tree)) { node in
                        NodeRow(node: node, model: model, dim: false, dimUnderscore: dimUnderscore, toggled: $toggled)
                    }
                }
                if !model.opened.isEmpty {
                    Section("Opened") {
                        ForEach(model.opened) { repo in
                            RepoRow(repo: repo, model: model, showGroup: true, dim: false)
                                .tag(SidebarItem.repo(repo.path))
                        }
                    }
                }
            } else {
                Section("Results") {
                    ForEach(matches) { repo in
                        RepoRow(repo: repo, model: model, showGroup: true, dim: false)
                            .tag(SidebarItem.repo(repo.path))
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .searchable(text: $filter, placement: .sidebar, prompt: "Filter")
        .safeAreaInset(edge: .bottom, spacing: 0) { footer }
        .overlay {
            if model.repos.isEmpty, filter.isEmpty { emptyState }
        }
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Toggle("Cloned only", isOn: $clonedOnly)
                .toggleStyle(.checkbox)
                .controlSize(.small)
            Spacer()
            if model.scanning {
                ProgressView().controlSize(.small)
            } else {
                Text("\(model.repos.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .help("Repositories in the catalog")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    @ViewBuilder private var emptyState: some View {
        if let error = model.manifestError {
            ContentUnavailableView("Cannot read the manifest", systemImage: "exclamationmark.triangle", description: Text(error))
        } else if model.config.rootURL == nil {
            ContentUnavailableView {
                Label("No catalog", systemImage: "tray")
            } description: {
                Text("Choose a folder of repositories, or a manifest that lists them.")
            } actions: {
                SettingsLink { Text("Open Settings…") }
            }
        }
    }

    /// The tree without repos that are not on disk, when asked to hide them.
    private func visible(_ nodes: [CatalogNode]) -> [CatalogNode] {
        guard clonedOnly else { return nodes }
        return nodes.compactMap { node in
            if let repo = node.repo {
                return model.isCloned(repo.path) ? node : nil
            }
            let children = visible(node.children)
            return children.isEmpty ? nil : CatalogNode(id: node.id, name: node.name, repo: nil, children: children)
        }
    }

    private var matches: [CatalogRepo] {
        model.repos
            .filter { !clonedOnly || model.isCloned($0.path) }
            .compactMap { repo in Fuzzy.score(filter, in: repo.path).map { (repo, $0) } }
            .sorted { $0.1 > $1.1 }
            .prefix(60)
            .map(\.0)
    }
}

/// A group, with its children, or a repo.
private struct NodeRow: View {
    let node: CatalogNode
    let model: AppModel
    /// Inside a dimmed group.
    let dim: Bool
    let dimUnderscore: Bool
    @Binding var toggled: Set<String>

    private var isUnderscore: Bool { dimUnderscore && node.name.hasPrefix("_") }

    var body: some View {
        if let repo = node.repo {
            RepoRow(repo: repo, model: model, showGroup: false, dim: dim)
                .tag(SidebarItem.repo(repo.path))
        } else {
            DisclosureGroup(isExpanded: expanded) {
                ForEach(node.children) { child in
                    NodeRow(node: child, model: model, dim: dim || isUnderscore, dimUnderscore: dimUnderscore, toggled: $toggled)
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "folder")
                        .foregroundStyle(.secondary)
                    Text(node.name)
                    Spacer(minLength: 4)
                    Text("\(node.repos.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
                .opacity(dim || isUnderscore ? 0.6 : 1)
            }
        }
    }

    /// Open by default, except the groups marked with an underscore.
    private var expanded: Binding<Bool> {
        Binding(
            get: { toggled.contains(node.id) == isUnderscore },
            set: { open in
                if open == isUnderscore { toggled.insert(node.id) } else { toggled.remove(node.id) }
            })
    }
}

private struct RepoRow: View {
    let repo: CatalogRepo
    let model: AppModel
    let showGroup: Bool
    let dim: Bool

    var body: some View {
        let snapshot = model.snapshots[repo.path]
        HStack(spacing: 6) {
            icon(snapshot)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 0) {
                Text(repo.name)
                    .lineLimit(1)
                    .foregroundStyle(snapshot == .missing ? .secondary : .primary)
                if showGroup, !folder.isEmpty {
                    Text(folder)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
            }
            // Two lines need the room a one-line row does not give them.
            .padding(.vertical, showGroup && !folder.isEmpty ? 3 : 0)
            Spacer(minLength: 4)
            if model.cloning.contains(repo.path) {
                ProgressView().controlSize(.mini)
            } else {
                HStack(spacing: 5) {
                    ForEach(model.headStates(repo.path).filter { $0.kind != .noUpstream }, id: \.self) { state in
                        StateBadge(state: state)
                    }
                }
            }
        }
        .opacity(dim ? 0.6 : 1)
        .contextMenu {
            if snapshot == .missing {
                Button("Clone") { model.clone(repo) }
                    .disabled(repo.url == nil)
            } else if let url = model.url(for: repo) {
                Button("Open in \(model.config.openIn)") { model.open(url) }
                Button("Show in Finder") { model.reveal(url) }
            }
            if let url = repo.url {
                Divider()
                Button("Copy URL") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url, forType: .string)
                }
            }
            if repo.isOpened {
                Divider()
                Button("Remove from Sidebar") { model.forget(repo) }
            }
        }
    }

    /// Where the repo is: its group, or for an opened one the folder it is in.
    private var folder: String {
        repo.isOpened
            ? ((repo.path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath
            : repo.group
    }

    @ViewBuilder private func icon(_ snapshot: RepoSnapshot?) -> some View {
        switch snapshot {
        case .missing:
            Image(systemName: "icloud.and.arrow.down").foregroundStyle(.tertiary)
        case .broken:
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.yellow)
        case .ready, nil:
            Image(systemName: "arrow.triangle.branch").foregroundStyle(.secondary)
        }
    }
}
