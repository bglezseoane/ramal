import RamalCore
import SwiftUI

/// Every local branch that needs attention, across the catalog.
struct OverviewView: View {
    @Bindable var model: AppModel

    /// Kinds shown; empty means all of them.
    @State private var kinds: Set<AttentionState.Kind> = []
    /// Top-level group shown; nil means all of them.
    @State private var group: String?
    /// Leaves out the repositories in groups whose name starts with `_`.
    @AppStorage(Pref.hideSetAside) private var hideSetAside = false
    @State private var selection = Set<AttentionItem.ID>()
    @State private var sortOrder = [KeyPathComparator(\AttentionItem.rank), KeyPathComparator(\AttentionItem.repoPath)]

    var body: some View {
        let known = model.attentionItems
        let everywhere = hideSetAside ? known.filter { !$0.repo.isSetAside } : known
        let all = everywhere.filter { group == nil || $0.repo.topGroup == group }
        let items = all
            .filter { kinds.isEmpty || !$0.kinds.isDisjoint(with: kinds) }
            .sorted(using: sortOrder)
        let targets = selection.isEmpty ? items : items.filter { selection.contains($0.id) }

        VStack(spacing: 0) {
            HStack(spacing: 0) {
                filters(all)
                if known.contains(where: \.repo.isSetAside) {
                    Toggle("Hide “_” groups", isOn: $hideSetAside)
                        .toggleStyle(.checkbox)
                        .fixedSize()
                        .help("Leave out the repositories in groups whose name starts with “_”")
                        .onChange(of: hideSetAside) { selection = [] }
                }
                groupPicker(everywhere)
            }
            Divider()
            if items.isEmpty {
                empty(all)
            } else {
                table(items)
            }
        }
        .navigationTitle("Overview")
        .navigationSubtitle(subtitle(items, targets))
        .toolbar {
            ToolbarItemGroup {
                Button {
                    model.planFetch(selection.isEmpty ? nil : targets)
                } label: {
                    Label(selection.isEmpty ? "Fetch All" : "Fetch", systemImage: "arrow.triangle.2.circlepath")
                }
                .help("Fetch \(selection.isEmpty ? "every cloned repository" : "the selected repositories")")

                Button {
                    model.planPull(targets)
                } label: {
                    Label("Pull", systemImage: "arrow.down.to.line")
                }
                .help("Fast-forward the branches that are behind")
                .disabled(!targets.contains { $0.kinds.contains(.behind) })

                Button {
                    model.planCleanUp(targets)
                } label: {
                    Label("Clean Up", systemImage: "scissors")
                }
                .help("Delete merged branches whose upstream is gone")
                .disabled(!targets.contains { $0.branch.upstreamGone && !$0.branch.isHead })
            }
        }
    }

    private func subtitle(_ items: [AttentionItem], _ targets: [AttentionItem]) -> String {
        if !selection.isEmpty { return "\(targets.count) of \(items.count) selected" }
        let repos = Set(items.map(\.repoPath)).count
        return items.isEmpty ? "" : "\(items.count) branches in \(repos) repositories"
    }

    private func filters(_ all: [AttentionItem]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(AttentionState.Kind.allCases, id: \.self) { kind in
                    let count = all.filter { $0.kinds.contains(kind) }.count
                    FilterChip(kind: kind, count: count, isOn: kinds.contains(kind)) {
                        if kinds.contains(kind) { kinds.remove(kind) } else { kinds.insert(kind) }
                        selection = []
                    }
                }
                if !kinds.isEmpty {
                    Button("Show All") { kinds = [] }
                        .buttonStyle(.link)
                        .padding(.leading, 4)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
    }

    /// Narrows the table to one top-level group of the catalog.
    private func groupPicker(_ everywhere: [AttentionItem]) -> some View {
        let groups = Set(everywhere.map(\.repo.topGroup)).sorted()
        return Picker("Group", selection: $group) {
            Text("All Groups").tag(String?.none)
            Divider()
            ForEach(groups, id: \.self) { name in
                Text(name.isEmpty ? "Top Level" : name).tag(String?.some(name))
            }
        }
        .labelsHidden()
        .fixedSize()
        .padding(.horizontal, 14)
        .onChange(of: group) { selection = [] }
        .onChange(of: groups) { _, groups in
            if let group, !groups.contains(group) { self.group = nil }
        }
    }

    private func table(_ items: [AttentionItem]) -> some View {
        Table(items, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Repository", value: \.repoPath) { item in
                HStack(spacing: 0) {
                    if !item.repo.group.isEmpty {
                        Text(item.repo.group + "/").foregroundStyle(.tertiary)
                    }
                    Text(item.repo.name)
                }
                .lineLimit(1)
                .truncationMode(.head)
            }
            .width(min: 140, ideal: 260)

            TableColumn("Branch", value: \.branchName) { item in
                HStack(spacing: 5) {
                    if item.branch.isHead {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.secondary)
                            .help("Checked out")
                    }
                    Text(item.branchName).lineLimit(1)
                }
            }
            .width(min: 100, ideal: 200)

            TableColumn("State", value: \.rank) { item in
                HStack(spacing: 5) {
                    ForEach(item.states, id: \.self) { StateBadge(state: $0, verbose: true) }
                }
            }
            .width(min: 140, ideal: 260)

            TableColumn("Last Commit", value: \.date) { item in
                Text(item.date.relative).foregroundStyle(.secondary)
            }
            .width(min: 80, ideal: 110)
        }
        .contextMenu(forSelectionType: AttentionItem.ID.self) { ids in
            if let item = items.first(where: { ids.contains($0.id) }) {
                Button("Open \(item.repo.name)") { model.selection = .repo(item.repoPath) }
            }
        } primaryAction: { ids in
            if let item = items.first(where: { ids.contains($0.id) }) {
                model.selection = .repo(item.repoPath)
            }
        }
    }

    @ViewBuilder private func empty(_ all: [AttentionItem]) -> some View {
        Group {
            if model.config.rootURL == nil {
                ContentUnavailableView {
                    Label("Welcome to Ramal", systemImage: "arrow.triangle.branch")
                } description: {
                    Text("Choose the folder that holds your repositories, or a manifest: a text file that lists them, cloned or not.")
                } actions: {
                    SettingsLink { Text("Open Settings…") }
                        .buttonStyle(.borderedProminent)
                }
            } else if let manifestError = model.manifestError {
                ContentUnavailableView {
                    Label("Cannot read the manifest", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(manifestError)
                } actions: {
                    SettingsLink { Text("Open Settings…") }
                }
            } else if model.scanning && all.isEmpty {
                ProgressView("Reading repositories…")
            } else if all.isEmpty {
                ContentUnavailableView(
                    "All clear", systemImage: "checkmark.circle",
                    description: Text("No branch has work to push, pull or commit."))
            } else {
                ContentUnavailableView(
                    "Nothing matches", systemImage: "line.3.horizontal.decrease.circle",
                    description: Text("No branch is in the states you picked."))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct FilterChip: View {
    let kind: AttentionState.Kind
    let count: Int
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: kind.symbol).font(.system(size: 9, weight: .bold))
                Text(kind.title)
                Text("\(count)").monospacedDigit().opacity(0.7)
            }
            .font(.callout)
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .foregroundStyle(isOn ? Color.white : (count == 0 ? Color.secondary : kind.color))
            .background(isOn ? kind.color : kind.color.opacity(count == 0 ? 0.06 : 0.14), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(count == 0 && !isOn)
    }
}

/// Lists what a bulk operation will touch, then shows it happening.
struct BulkSheet: View {
    let run: BulkRun
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(run.title).font(.headline)
                Text(run.explanation)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(18)

            Divider()
            if run.steps.isEmpty {
                Text("Nothing to do.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                List(run.steps) { step in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        indicator(step.state).frame(width: 16)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(step.repoPath).lineLimit(1).truncationMode(.head)
                            Text(step.summary).font(.caption).foregroundStyle(.secondary)
                            if case .failed(let message) = step.state {
                                Text(message)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.red)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .frame(minHeight: 160, idealHeight: 300)
            }
            Divider()

            HStack {
                if run.completed {
                    Text(run.failures == 0 ? "Done." : "\(run.failures) could not be completed.")
                        .foregroundStyle(run.failures == 0 ? Color.secondary : Color.red)
                } else if run.started {
                    ProgressView().controlSize(.small)
                }
                Spacer()
                if run.completed {
                    Button("Close", action: close).keyboardShortcut(.defaultAction)
                } else if run.started {
                    Button("Stop", role: .destructive) { run.stop() }
                        .keyboardShortcut(.cancelAction)
                } else {
                    Button("Cancel", role: .cancel, action: close)
                        .keyboardShortcut(.cancelAction)
                    Button(run.action) { run.start() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(run.steps.isEmpty)
                }
            }
            .padding(14)
        }
        .frame(width: 520)
        // While it runs, Esc stops it rather than hiding it.
        .interactiveDismissDisabled(run.started && !run.completed)
    }

    @ViewBuilder private func indicator(_ state: BulkRun.State) -> some View {
        switch state {
        case .pending: Image(systemName: "circle").foregroundStyle(.tertiary)
        case .running: ProgressView().controlSize(.mini)
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        }
    }
}
