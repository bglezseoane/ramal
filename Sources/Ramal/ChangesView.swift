import RamalCore
import SwiftUI

extension ChangedFile.Kind {
    var letter: String {
        switch self {
        case .modified: return "M"
        case .added: return "A"
        case .deleted: return "D"
        case .renamed: return "R"
        case .copied: return "C"
        case .typeChanged: return "T"
        case .untracked: return "?"
        }
    }

    var color: Color {
        switch self {
        case .modified, .typeChanged: return .orange
        case .added: return .green
        case .deleted: return .red
        case .renamed, .copied: return .blue
        case .untracked: return .gray
        }
    }
}

extension ChangedFile {
    var stagedKey: ChangeKey { ChangeKey(path: path, staged: true) }
    var unstagedKey: ChangeKey { ChangeKey(path: path, staged: false) }
}

/// A patch as coloured text, or a spinner while it is read.
struct PatchBody: View {
    let patch: PatchText?

    var body: some View {
        if let patch {
            if patch.text.characters.isEmpty {
                Text("No change in the content.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ScrollView(.horizontal) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(patch.text)
                            .font(.system(size: 11.5, design: .monospaced))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: true, vertical: true)
                        if patch.truncated {
                            Text("The patch is longer than \(Patch.lineLimit) lines; the rest is not shown.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        } else {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity)
                .padding(10)
        }
    }
}

/// The header of a file that folds: a chevron, then whatever names it.
struct FoldHeader<Content: View>: View {
    let expanded: Bool
    let toggle: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(expanded ? 90 : 0))
                .frame(width: 10)
            content
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(Color.accentColor.opacity(0.08))
        .contentShape(Rectangle())
        .onTapGesture(perform: toggle)
    }
}

/// Where a commit is made: the message, and the changes to stage, unstage
/// or discard, each with its patch.
struct CommitPanel: View {
    @Bindable var model: RepoModel

    var body: some View {
        VStack(spacing: 0) {
            composer
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if model.changes.isEmpty {
                        Text("Nothing to commit. Amend can still reword the last commit.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(12)
                    }
                    if !model.unstagedFiles.isEmpty {
                        sectionHeader("Unstaged", count: model.unstagedFiles.count) {
                            Button("Discard All…") { model.discardAll() }
                            Button("Stage All") { model.stageAll() }
                        }
                        // A file with both sides is in both lists: the side tells its rows apart.
                        ForEach(model.unstagedFiles, id: \.unstagedKey) { ChangeRow(model: model, file: $0, staged: false) }
                    }
                    if !model.stagedFiles.isEmpty {
                        sectionHeader("Staged", count: model.stagedFiles.count) {
                            Button("Unstage All") { model.unstageAll() }
                        }
                        ForEach(model.stagedFiles, id: \.stagedKey) { ChangeRow(model: model, file: $0, staged: true) }
                    }
                }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .disabled(model.busy != nil)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextEditor(text: $model.draft)
                .font(.system(size: 12, design: .monospaced))
                .scrollContentBackground(.hidden)
                .frame(height: 96)
                .padding(4)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.separator))
                .overlay(alignment: .topLeading) {
                    if model.draft.isEmpty {
                        Text("Commit message")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .allowsHitTesting(false)
                    }
                }
            HStack {
                Toggle("Amend last commit", isOn: $model.amend)
                    .disabled(model.status.oid == nil)
                    .help("Replace the last commit with it plus what is staged")
                Spacer()
                Button(commitTitle) { model.commit() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!model.canCommit)
                    .help(commitHelp)
            }
        }
        .padding(12)
        .background(.bar)
    }

    private var commitTitle: String {
        if model.amend { return "Amend" }
        switch model.stagedFiles.count {
        case 0: return "Commit"
        case 1: return "Commit 1 file"
        case let count: return "Commit \(count) files"
        }
    }

    private var commitHelp: String {
        if model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Write a message first" }
        if !model.amend, model.stagedFiles.isEmpty { return "Stage something first" }
        return "⌘↩"
    }

    private func sectionHeader(_ title: String, count: Int, @ViewBuilder buttons: () -> some View) -> some View {
        HStack(spacing: 8) {
            Text("\(title) (\(count))")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer()
            buttons()
        }
        .controlSize(.small)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }
}

/// One side of a changed file in the commit panel.
private struct ChangeRow: View {
    let model: RepoModel
    let file: ChangedFile
    let staged: Bool

    private var key: ChangeKey { ChangeKey(path: file.path, staged: staged) }
    private var kind: ChangedFile.Kind { (staged ? file.staged : file.unstaged) ?? .modified }

    var body: some View {
        let expanded = model.expanded.contains(key)
        VStack(spacing: 0) {
            FoldHeader(expanded: expanded, toggle: { model.toggle(key) }) {
                Text(kind.letter)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
                    .frame(width: 16, height: 16)
                    .background(kind.color, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                Text(file.path)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                if staged {
                    Button("Unstage") { model.unstage(file) }
                } else {
                    Button(file.hasNoCopyInGit ? "Trash…" : "Discard…") { model.discard(file) }
                    Button("Stage") { model.stage(file) }
                }
            }
            .controlSize(.small)
            .help(file.title(of: kind))
            .contextMenu {
                Button("Open File") { model.openFile(file.path) }
                    .disabled(kind == .deleted)
                Button("Copy Path") { model.copy(file.path) }
            }
            if expanded {
                PatchBody(patch: model.patches[key])
            }
            Divider()
        }
    }
}
