import RamalCore
import SwiftUI

private struct PaletteItem: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let symbol: String
    let run: () -> Void
}

/// ⌘K: jump to a repository or branch, or run an action, by typing.
struct PaletteView: View {
    @Bindable var model: AppModel

    @State private var query = PaletteView.initialQuery

    /// Empty, except for `-snapshot` runs given `-paletteQuery` (see DebugSnapshot).
    private static var initialQuery: String {
        #if DEBUG
        UserDefaults.standard.string(forKey: "paletteQuery") ?? ""
        #else
        ""
        #endif
    }
    private static let rowHeight: CGFloat = 28
    @State private var index = 0
    @FocusState private var focused: Bool

    var body: some View {
        let items = results
        ZStack(alignment: .top) {
            Color.black.opacity(0.12)
                .ignoresSafeArea()
                .onTapGesture(perform: close)

            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Go to a repository or branch, or run an action", text: $query)
                        .textFieldStyle(.plain)
                        .font(.title3)
                        .focused($focused)
                        .onSubmit { run(items) }
                        .onKeyPress(.downArrow) { move(1, in: items) }
                        .onKeyPress(.upArrow) { move(-1, in: items) }
                        .onKeyPress(.escape) {
                            close()
                            return .handled
                        }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)

                if !items.isEmpty {
                    Divider()
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(Array(items.enumerated()), id: \.element.id) { position, item in
                                    row(item, selected: position == index)
                                        .id(position)
                                        .onTapGesture {
                                            index = position
                                            run(items)
                                        }
                                }
                            }
                            .padding(6)
                        }
                        // A scroll view takes all the height it may: give it what its rows need.
                        .frame(height: min(340, CGFloat(items.count) * PaletteView.rowHeight + 12))
                        .onChange(of: index) { _, position in proxy.scrollTo(position) }
                    }
                }
            }
            .frame(width: 580)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.separator))
            .shadow(color: .black.opacity(0.25), radius: 24, y: 10)
            .padding(.top, 70)
        }
        .onAppear { focused = true }
        .onChange(of: query) { index = 0 }
        .onExitCommand(perform: close)
    }

    private func row(_ item: PaletteItem, selected: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: item.symbol)
                .foregroundStyle(selected ? Color.white : Color.secondary)
                .frame(width: 18)
            Text(item.title).lineLimit(1)
            Spacer(minLength: 8)
            Text(item.subtitle)
                .font(.callout)
                .foregroundStyle(selected ? Color.white.opacity(0.8) : Color.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .frame(height: PaletteView.rowHeight)
        .foregroundStyle(selected ? Color.white : Color.primary)
        .background(selected ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .contentShape(Rectangle())
    }

    private func move(_ step: Int, in items: [PaletteItem]) -> KeyPress.Result {
        guard !items.isEmpty else { return .handled }
        index = min(max(index + step, 0), items.count - 1)
        return .handled
    }

    private func run(_ items: [PaletteItem]) {
        guard items.indices.contains(index) else { return }
        let item = items[index]
        close()
        item.run()
    }

    private func close() {
        model.paletteShown = false
    }

    // MARK: Items

    /// Without a query: what can be done here. With one: the best matches
    /// among actions, branches of the open repo, what can be done to each of
    /// them, and every repo.
    private var results: [PaletteItem] {
        let here = actions + branches
        if query.trimmingCharacters(in: .whitespaces).isEmpty {
            return Array(here.prefix(40))
        }
        return (here + branchActions + repositories)
            .compactMap { item in Fuzzy.score(query, in: item.title).map { (item, $0) } }
            .sorted { $0.1 > $1.1 }
            .prefix(40)
            .map(\.0)
    }

    private var actions: [PaletteItem] {
        var items = [
            PaletteItem(id: "a:overview", title: "Overview", subtitle: "Go", symbol: "square.grid.2x2") { model.selection = .overview },
            PaletteItem(id: "a:fetch-all", title: "Fetch All Repositories", subtitle: "Action", symbol: "arrow.triangle.2.circlepath") {
                model.planFetch(nil)
            },
        ]
        guard let repo = model.repoModel else { return items }
        let name = repo.repo.name
        items += [
            PaletteItem(id: "a:fetch", title: "Fetch", subtitle: name, symbol: "arrow.triangle.2.circlepath") { repo.fetch() },
            PaletteItem(id: "a:pull", title: "Pull", subtitle: name, symbol: "arrow.down.to.line") { repo.pull() },
            PaletteItem(id: "a:push", title: "Push", subtitle: name, symbol: "arrow.up.to.line") { repo.push() },
            PaletteItem(id: "a:new", title: "New Branch…", subtitle: name, symbol: "plus") {
                repo.prompt = .newBranch(from: repo.head?.name ?? "HEAD")
            },
            PaletteItem(id: "a:open", title: "Open in \(model.config.openIn)", subtitle: name, symbol: "arrow.up.forward.app") {
                repo.openElsewhere()
            },
        ]
        if let progress = repo.inProgress {
            items += [
                PaletteItem(id: "a:continue", title: "Continue \(progress.noun.capitalized)", subtitle: name, symbol: "play") {
                    repo.proceed()
                },
                PaletteItem(id: "a:abort", title: "Abort \(progress.noun.capitalized)", subtitle: name, symbol: "xmark") {
                    repo.abort()
                },
            ]
        }
        return items
    }

    /// The branch menu's actions, by name: "Merge feature into main".
    /// Destructive ones still ask first, through the same model methods.
    private var branchActions: [PaletteItem] {
        guard let repo = model.repoModel else { return [] }
        let name = repo.repo.name
        var items: [PaletteItem] = []
        for branch in repo.branches {
            let id = branch.ref
            if let head = repo.head, head.ref != branch.ref {
                items.append(PaletteItem(
                    id: "m:" + id, title: "Merge \(branch.name) into \(head.name)", subtitle: name,
                    symbol: "arrow.triangle.merge") { repo.merge(branch) })
                items.append(PaletteItem(
                    id: "rb:" + id, title: "Rebase \(head.name) onto \(branch.name)", subtitle: name,
                    symbol: "arrow.triangle.pull") { repo.rebase(onto: branch) })
            }
            if branch.isRemote {
                items.append(PaletteItem(
                    id: "d:" + id, title: "Delete \(branch.name) from \(branch.remote ?? "remote")…", subtitle: name,
                    symbol: "trash") { repo.delete(branch) })
                continue
            }
            items.append(PaletteItem(
                id: "rn:" + id, title: "Rename \(branch.name)…", subtitle: name, symbol: "pencil") {
                    repo.prompt = .rename(branch)
                })
            if branch.upstreamRef != nil, !branch.upstreamGone, !branch.hasLocalUpstream {
                items.append(PaletteItem(
                    id: "fp:" + id, title: "Force Push \(branch.name)…", subtitle: name,
                    symbol: "exclamationmark.arrow.triangle.2.circlepath") { repo.confirmForcePush(branch) })
            }
            if !branch.isHead {
                items.append(PaletteItem(
                    id: "d:" + id, title: "Delete \(branch.name)…", subtitle: name, symbol: "trash") { repo.delete(branch) })
            }
        }
        return items
    }

    private var branches: [PaletteItem] {
        guard let repo = model.repoModel else { return [] }
        return repo.branches.filter { !$0.isHead }.map { branch in
            PaletteItem(
                id: "b:" + branch.ref, title: branch.name, subtitle: "Check out",
                symbol: branch.isRemote ? "cloud" : "arrow.triangle.branch"
            ) { repo.checkout(branch) }
        }
    }

    private var repositories: [PaletteItem] {
        model.repos.map { repo in
            PaletteItem(
                id: "r:" + repo.path, title: repo.path,
                subtitle: model.isCloned(repo.path) ? "Repository" : "Not cloned",
                symbol: model.isCloned(repo.path) ? "folder" : "icloud.and.arrow.down"
            ) { model.selection = .repo(repo.path) }
        }
    }
}
