import RamalCore
import SwiftUI

struct RepoView: View {
    @Bindable var model: RepoModel
    let openIn: String

    var body: some View {
        VStack(spacing: 0) {
            if model.inProgress != nil || !model.conflicts.isEmpty {
                progressBanner
            }
            if let error = model.error {
                errorBar(error)
            }
            HSplitView {
                BranchList(model: model)
                    .frame(minWidth: 190, idealWidth: 240, maxWidth: 320)
                VSplitView {
                    if !model.conflicts.isEmpty || !model.resolvedPaths.isEmpty {
                        ConflictList(model: model)
                    }
                    if !model.changes.isEmpty {
                        ChangeList(model: model)
                    }
                    // A conflict being resolved takes the place of the history.
                    if let file = model.selectedConflictFile {
                        ConflictDetail(model: model, file: file)
                            .frame(minHeight: 200, idealHeight: 520)
                    } else {
                        GraphList(model: model)
                            .frame(minHeight: 160, idealHeight: 420)
                        // The graph keeps the whole height until a change or a commit is picked.
                        if let file = model.selectedChangeFile {
                            ChangeDetail(model: model, file: file)
                                .frame(minHeight: 110, idealHeight: 280)
                        } else if model.selectedCommit != nil {
                            CommitDetailView(model: model)
                                .frame(minHeight: 110, idealHeight: 280)
                        }
                    }
                }
                .frame(minWidth: 420)
                .layoutPriority(1)
            }
        }
        .navigationTitle(model.repo.name)
        .navigationSubtitle(model.headName)
        .toolbar { toolbar }
        .sheet(item: $model.prompt) { NameSheet(prompt: $0, model: model) }
        .alert(
            model.confirmation?.title ?? "",
            isPresented: Binding(get: { model.confirmation != nil }, set: { if !$0 { model.confirmation = nil } }),
            presenting: model.confirmation
        ) { confirmation in
            Button(confirmation.action, role: .destructive) {
                model.run(confirmation.operations, label: confirmation.label)
            }
            Button("Cancel", role: .cancel) {}
        } message: { confirmation in
            Text(confirmation.message)
        }
        .confirmationDialog(
            model.drop.map { "“\($0.source.name)” and “\($0.target.name)”" } ?? "",
            isPresented: Binding(get: { model.drop != nil }, set: { if !$0 { model.drop = nil } }),
            titleVisibility: .visible,
            presenting: model.drop
        ) { drop in
            if model.canMerge(drop) {
                Button("Merge \(drop.source.name) into \(drop.target.name)") { model.merge(drop) }
            }
            if model.canRebase(drop) {
                Button("Rebase \(drop.source.name) onto \(drop.target.name)") { model.rebase(drop) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { drop in
            Text(drop.target.isHead || !model.canMerge(drop) ? "" : "Merging checks out \(drop.target.name) first.")
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .status) {
            if let busy = model.busy {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(busy).font(.callout).foregroundStyle(.secondary)
                    Button { model.stop() } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Stop")
                }
            }
        }
        ToolbarItemGroup {
            Button { model.fetch() } label: { Label("Fetch", systemImage: "arrow.triangle.2.circlepath") }
                .help("Fetch all remotes")
            Button { model.pull() } label: { Label("Pull", systemImage: "arrow.down.to.line") }
                .help("Pull the checked-out branch")
            Button { model.push() } label: { Label("Push", systemImage: "arrow.up.to.line") }
                .help("Push the checked-out branch")
        }
        ToolbarItem {
            Button {
                model.prompt = .newBranch(from: model.head?.name ?? "HEAD")
            } label: {
                Label("New Branch", systemImage: "plus")
            }
            .help("New branch from the checked-out one")
        }
        ToolbarItem {
            Toggle(isOn: $model.onlySelectedBranch) {
                Label("Selected Branch Only", systemImage: "line.3.horizontal.decrease")
            }
            .help("Show only the history of the selected branch")
        }
        ToolbarItem {
            Button { model.openElsewhere() } label: { Label("Open in \(openIn)", systemImage: "arrow.up.forward.app") }
                .help("Open in \(openIn)")
        }
    }

    private var progressBanner: some View {
        let count = model.conflicts.count
        return Bar(tint: .yellow) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.inProgress.map { "A \($0.noun) is in progress" } ?? "This repository has conflicts")
                    .fontWeight(.medium)
                Text(bannerDetail(conflicts: count))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open in \(openIn)") { model.openElsewhere() }
            if model.inProgress != nil {
                Button("Abort") { model.abort() }
                Button("Continue") { model.proceed() }
                    .buttonStyle(.borderedProminent)
                    .disabled(count > 0)
                    .help(count > 0 ? "Resolve every file first" : "Finish it")
            }
        }
        .disabled(model.busy != nil)
    }

    private func bannerDetail(conflicts count: Int) -> String {
        guard count > 0 else { return "Nothing is left to resolve. Continue to finish it." }
        let files = count == 1 ? "1 file has conflicts" : "\(count) files have conflicts"
        return model.inProgress == nil ? files + ". Resolve them below." : files + ". Resolve them below, then continue."
    }

    private func errorBar(_ message: String) -> some View {
        Bar(tint: .red) {
            Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
            ScrollView {
                Text(message)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 96)
            .fixedSize(horizontal: false, vertical: true)
            Button {
                model.error = nil
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Dismiss")
        }
    }
}

// MARK: Branches

private struct BranchList: View {
    @Bindable var model: RepoModel

    var body: some View {
        List(selection: $model.selectedBranch) {
            Section("Local") {
                ForEach(model.localBranches) { branch in
                    BranchRow(branch: branch, model: model).tag(branch.ref)
                }
            }
            ForEach(model.remoteGroups, id: \.remote) { group in
                Section(group.remote) {
                    ForEach(group.branches) { branch in
                        BranchRow(branch: branch, model: model).tag(branch.ref)
                    }
                }
            }
            if !model.tags.isEmpty {
                Section("Tags") {
                    ForEach(model.tags) { tag in
                        TagRow(tag: tag).tag(tag.ref)
                    }
                }
            }
        }
        .listStyle(.inset)
        .contextMenu(forSelectionType: String.self) { refs in
            if let branch = model.branch(refs.first) {
                BranchMenu(branch: branch, model: model)
            } else if let tag = model.tag(refs.first) {
                Button("New Branch from \(tag.name)…") { model.prompt = .newBranch(from: tag.ref) }
                Button("Copy Name") { model.copy(tag.name) }
            }
        } primaryAction: { refs in
            if let branch = model.branch(refs.first) { model.checkout(branch) }
        }
        .onChange(of: model.selectedBranch) { _, ref in
            if let hash = model.branch(ref)?.hash ?? model.tag(ref)?.hash { model.reveal(hash) }
        }
        .disabled(model.busy != nil)
    }
}

private struct BranchRow: View {
    let branch: Branch
    let model: RepoModel
    @State private var targeted = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark")
                .font(.system(size: 9, weight: .heavy))
                .foregroundStyle(Color.accentColor)
                .opacity(branch.isHead ? 1 : 0)
                .frame(width: 12)
            Text(branch.isRemote ? branch.remoteBranchName : branch.name)
                .fontWeight(branch.isHead ? .semibold : .regular)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            HStack(spacing: 5) {
                ForEach(Attention.states(for: branch, status: model.status), id: \.self) { StateBadge(state: $0) }
            }
        }
        .padding(.vertical, 1)
        .listRowSeparator(.hidden)
        .listRowBackground(targeted ? Color.accentColor.opacity(0.2) : nil)
        .help(tooltip)
        .draggable(branch.ref)
        .dropDestination(for: String.self) { refs, _ in
            guard let ref = refs.first, ref != branch.ref else { return false }
            model.dropped(ref, on: branch)
            return true
        } isTargeted: { targeted = $0 }
    }

    private var tooltip: String {
        var lines = [branch.name]
        if let upstream = branch.upstream { lines.append("Tracks " + upstream + (branch.upstreamGone ? " (gone)" : "")) }
        if !branch.subject.isEmpty { lines.append(branch.subject) }
        return lines.joined(separator: "\n")
    }
}

private struct TagRow: View {
    let tag: Tag

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "tag")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 12)
            Text(tag.name)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.vertical, 1)
        .listRowSeparator(.hidden)
        .help(tag.name)
    }
}

/// Everything that can be done to a branch.
private struct BranchMenu: View {
    let branch: Branch
    let model: RepoModel

    var body: some View {
        Button("Check Out") { model.checkout(branch) }
            .disabled(branch.isHead)

        if let head = model.head, head.ref != branch.ref {
            Divider()
            Button("Merge into \(head.name)") { model.merge(branch) }
            Button("Rebase \(head.name) onto \(branch.name)") { model.rebase(onto: branch) }
        }

        if !branch.isRemote {
            Divider()
            Button("Pull") { model.pull(branch) }
                .disabled(branch.upstreamRef == nil || branch.upstreamGone)
            Button("Push") { model.push(branch) }
            Button("Force Push…") { model.confirmForcePush(branch) }
                .disabled(branch.upstreamRef == nil || branch.upstreamGone)
            Menu("Set Upstream") {
                ForEach(model.branches.filter(\.isRemote)) { remote in
                    Button(remote.name) { model.setUpstream(branch, to: remote) }
                        .disabled(remote.ref == branch.upstreamRef)
                }
            }
            .disabled(!model.branches.contains(where: \.isRemote))
        }

        Divider()
        Button("New Branch from \(branch.name)…") { model.prompt = .newBranch(from: branch.name) }
        if !branch.isRemote {
            Button("Rename…") { model.prompt = .rename(branch) }
        }
        Button("Copy Name") { model.copy(branch.name) }

        Divider()
        if branch.isRemote {
            Button("Delete from \(branch.remote ?? "remote")…", role: .destructive) { model.delete(branch) }
        } else {
            Button("Delete…", role: .destructive) { model.delete(branch) }
                .disabled(branch.isHead)
        }
    }
}

// MARK: Graph

private struct GraphList: View {
    @Bindable var model: RepoModel
    @FocusState private var focused: Bool

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(model.rows) { row in
                        CommitRow(
                            row: row, lanes: model.graphLanes,
                            refs: model.refsByHash[row.id] ?? [],
                            tags: model.tagsByHash[row.id] ?? [],
                            selected: model.selectedCommit == row.id
                        )
                        .id(row.id)
                        .onTapGesture {
                            // A second click on the selected commit closes its detail.
                            model.selectedCommit = model.selectedCommit == row.id ? nil : row.id
                            focused = true
                        }
                        .contextMenu {
                            Button("New Branch Here…") { model.prompt = .newBranch(from: row.commit.hash) }
                            Divider()
                            Button("Copy Hash") { model.copy(row.commit.hash) }
                            Button("Copy Subject") { model.copy(row.commit.subject) }
                        }
                    }
                    if model.hasMore {
                        ProgressView()
                            .controlSize(.small)
                            .frame(maxWidth: .infinity, minHeight: Theme.rowHeight)
                            .id(model.rows.count)
                            .task(id: "\(model.rowsGeneration):\(model.rows.count)") { await model.loadMore() }
                    }
                }
                .padding(.vertical, 4)
            }
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .onMoveCommand { direction in
                guard let target = neighbour(direction) else { return }
                model.selectedCommit = target
                proxy.scrollTo(target)
            }
            .onExitCommand { model.selectedCommit = nil }
            .onChange(of: model.scrollTarget) { _, target in
                guard let target else { return }
                withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(target, anchor: .center) }
                model.scrollTarget = nil
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .overlay {
            if model.historyLoaded, model.rows.isEmpty {
                ContentUnavailableView(
                    "No commits", systemImage: "circle.dotted",
                    description: Text(model.onlySelectedBranch && model.selectedBranch == nil
                        ? "Select a branch to see its history." : "This repository has no history yet."))
            }
        }
    }

    private func neighbour(_ direction: MoveCommandDirection) -> String? {
        guard direction == .up || direction == .down else { return nil }
        guard let current = model.rows.firstIndex(where: { $0.id == model.selectedCommit }) else {
            return model.rows.first?.id
        }
        let next = current + (direction == .down ? 1 : -1)
        return model.rows.indices.contains(next) ? model.rows[next].id : nil
    }
}

// MARK: Commit detail

private struct CommitDetailView: View {
    let model: RepoModel

    var body: some View {
        Group {
            if let detail = model.detail {
                VStack(alignment: .leading, spacing: 0) {
                    header(detail.commit)
                    Divider()
                    ScrollView([.vertical, .horizontal]) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(detail.text)
                                .font(.system(size: 11.5, design: .monospaced))
                                .textSelection(.enabled)
                                .fixedSize(horizontal: true, vertical: true)
                            if detail.truncated {
                                Text("The patch is longer than \(Patch.lineLimit) lines; the rest is not shown.")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            } else {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    private func header(_ commit: Commit) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(commit.subject)
                .font(.headline)
                .textSelection(.enabled)
                .lineLimit(2)
            HStack(spacing: 8) {
                Text(commit.author)
                Text(commit.date.formatted(date: .abbreviated, time: .shortened))
                if commit.parents.count > 1 {
                    Text("merge of \(commit.parents.count)")
                }
                Spacer()
                Button {
                    model.copy(commit.hash)
                } label: {
                    HStack(spacing: 4) {
                        Text(commit.shortHash).font(.callout.monospaced())
                        Image(systemName: "doc.on.doc").font(.caption)
                    }
                }
                .buttonStyle(.plain)
                .help("Copy the full hash")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
    }
}

// MARK: Naming

/// Asks for the name of a new or renamed branch.
private struct NameSheet: View {
    let prompt: Prompt
    let model: RepoModel

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var checkout = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
            }
            TextField("Branch name", text: $name)
                .textFieldStyle(.roundedBorder)
                .onSubmit(confirm)
            if case .newBranch = prompt {
                Toggle("Check it out", isOn: $checkout)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(action, action: confirm)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!valid)
            }
        }
        .padding(18)
        .frame(width: 380)
        .onAppear {
            if case .rename(let branch) = prompt { name = branch.name }
        }
    }

    private var title: String {
        if case .rename = prompt { return "Rename Branch" }
        return "New Branch"
    }

    private var subtitle: String {
        switch prompt {
        case .newBranch(let from): return "Starting at " + (from.count == 40 ? String(from.prefix(7)) : from)
        case .rename(let branch): return "Currently “\(branch.name)”"
        }
    }

    private var action: String {
        if case .rename = prompt { return "Rename" }
        return "Create"
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

    private var valid: Bool {
        guard !trimmed.isEmpty, !trimmed.contains(" ") else { return false }
        if case .rename(let branch) = prompt { return trimmed != branch.name }
        return true
    }

    private func confirm() {
        guard valid else { return }
        switch prompt {
        case .newBranch(let from): model.create(name: trimmed, from: from, checkout: checkout)
        case .rename(let branch): model.rename(branch, to: trimmed)
        }
        dismiss()
    }
}
