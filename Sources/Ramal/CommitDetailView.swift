import RamalCore
import SwiftUI

/// A commit: who, when, what it says and what it changed, file by file.
struct CommitDetailView: View {
    let model: RepoModel

    var body: some View {
        Group {
            if let detail = model.detail {
                CommitFiles(model: model, detail: detail)
                    // Folding starts over with each commit.
                    .id(detail.commit.hash)
            } else {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}

private struct CommitFiles: View {
    let model: RepoModel
    let detail: CommitDetail
    @State private var collapsed: Set<String>

    init(model: RepoModel, detail: CommitDetail) {
        self.model = model
        self.detail = detail
        // In a long patch, only the files that fit in the first lines start unfolded.
        var lines = 0
        var folded: Set<String> = []
        for file in detail.files {
            if lines > Patch.lineLimit { folded.insert(file.id) }
            lines += file.file.added + file.file.removed
        }
        _collapsed = State(initialValue: folded)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                header
                Divider()
                if !detail.files.isEmpty {
                    Button(collapsed.isEmpty ? "Collapse All" : "Expand All") {
                        collapsed = collapsed.isEmpty ? Set(detail.files.map(\.id)) : []
                    }
                    .buttonStyle(.link)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                }
                ForEach(detail.files) { file in
                    let expanded = !collapsed.contains(file.id)
                    FoldHeader(expanded: expanded, toggle: {
                        if collapsed.remove(file.id) == nil { collapsed.insert(file.id) }
                    }) {
                        Text(file.file.path)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        CountBadge(text: "-\(file.file.removed)", color: .red)
                        CountBadge(text: "+\(file.file.added)", color: .green)
                        Spacer(minLength: 0)
                    }
                    .contextMenu {
                        Button("Copy Path") { model.copy(file.file.path) }
                    }
                    if expanded {
                        PatchBody(patch: file.patch)
                    }
                    Divider()
                }
            }
        }
    }

    private var header: some View {
        let commit = detail.commit
        let message = detail.message.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        let body = message.count > 1 ? message[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let labels = ((model.refsByHash[commit.hash] ?? []).map(RefLabel.init) + (model.tagsByHash[commit.hash] ?? []).map(RefLabel.init))
            .sorted { ($0.kind, $0.name) < ($1.kind, $1.name) }
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Text(message.first.map(String.init) ?? commit.subject)
                    .font(.headline)
                if !body.isEmpty {
                    Text(body)
                        .font(.system(size: 11.5, design: .monospaced))
                }
            }
            .textSelection(.enabled)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 4) {
                row("Commit") {
                    Button {
                        model.copy(commit.hash)
                    } label: {
                        HStack(spacing: 4) {
                            Text(commit.hash).font(.callout.monospaced()).lineLimit(1).truncationMode(.middle)
                            Image(systemName: "doc.on.doc").font(.caption)
                        }
                    }
                    .buttonStyle(.plain)
                    .help("Copy the hash")
                }
                row("Author") { Text(commit.author) }
                row("Date") { Text(commit.date.formatted(date: .abbreviated, time: .shortened)) }
                if !commit.parents.isEmpty {
                    row(commit.parents.count > 1 ? "Parents" : "Parent") {
                        HStack(spacing: 8) {
                            ForEach(commit.parents, id: \.self) { parent in
                                Button(String(parent.prefix(7))) { model.reveal(parent) }
                                    .buttonStyle(.link)
                                    .font(.callout.monospaced())
                                    .help("Show this commit")
                            }
                        }
                    }
                }
                if !labels.isEmpty {
                    row("Refs") {
                        HStack(spacing: 5) {
                            ForEach(labels) { RefTag(label: $0) }
                        }
                    }
                }
                row("Stats") {
                    HStack(spacing: 5) {
                        Text(detail.files.count == 1 ? "1 file changed" : "\(detail.files.count) files changed")
                        CountBadge(text: "-\(detail.files.reduce(0) { $0 + $1.file.removed })", color: .red)
                        CountBadge(text: "+\(detail.files.reduce(0) { $0 + $1.file.added })", color: .green)
                    }
                }
            }
            .font(.callout)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ title: String, @ViewBuilder value: () -> some View) -> some View {
        GridRow {
            Text(title)
                .foregroundStyle(.secondary)
                .gridColumnAlignment(.trailing)
            value()
        }
    }
}

/// Lines removed or added, as in `-3` and `+25`.
private struct CountBadge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption.monospacedDigit())
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(color.opacity(0.2), in: RoundedRectangle(cornerRadius: 3, style: .continuous))
            .fixedSize()
    }
}
