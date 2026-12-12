import RamalCore
import SwiftUI

extension ConflictSide {
    var color: Color { self == .ours ? .blue : .orange }
}

// MARK: Files

/// The files in conflict, and those resolved since the operation stopped.
struct ConflictList: View {
    @Bindable var model: RepoModel

    private var rows: Int { model.conflicts.count + model.resolvedPaths.count }

    var body: some View {
        List(selection: $model.selectedConflict) {
            ForEach(model.conflicts) { file in
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                        .frame(width: 16)
                    Text(file.path)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 8)
                    Text(file.title)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .tag(file.path)
                .listRowSeparator(.hidden)
                .contextMenu { ConflictFileActions(model: model, file: file) }
            }
            ForEach(model.resolvedPaths, id: \.self) { path in
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .frame(width: 16)
                    Text(path)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 8)
                    Button("Restore Conflict") { model.restoreConflict(path) }
                        .controlSize(.small)
                        .help("Put this file back in conflict, as git left it")
                }
                .selectionDisabled()
                .listRowSeparator(.hidden)
            }
        }
        .listStyle(.inset)
        // As tall as its rows, so the file being resolved gets the room.
        .frame(minHeight: 56, maxHeight: max(56, min(CGFloat(rows) * 28 + 16, 240)))
        .disabled(model.busy != nil)
    }
}

/// What can be done to a whole file in conflict.
private struct ConflictFileActions: View {
    let model: RepoModel
    let file: ConflictFile

    var body: some View {
        ForEach([ConflictSide.ours, .theirs], id: \.self) { side in
            let title = side.title(during: model.inProgress)
            Button(file.has(side) ? "Use “\(title)”" : "Delete the File, as in “\(title)”") {
                model.take(side, for: file)
            }
            .help(file.has(side)
                ? "Resolve the whole file with this version"
                : "This side has no such file: resolve by deleting it")
        }
        Button("Mark Resolved") { model.markResolved(file) }
            .disabled(file.kind == .bothDeleted)
            .help("Stage the file as it is now on disk")
        Button("Open File") { model.openFile(file.path) }
            .disabled(file.kind == .bothDeleted)
    }
}

// MARK: One file

struct ConflictDetail: View {
    let model: RepoModel
    let file: ConflictFile

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let document = model.conflictDocument {
                ScrollView {
                    LazyVStack(spacing: 14) {
                        ForEach(document.blocks.indices, id: \.self) { index in
                            ConflictBlockCard(
                                block: document.blocks[index], index: index, count: document.blocks.count,
                                choice: model.choices.indices.contains(index) ? model.choices[index] : nil,
                                progress: model.inProgress
                            ) { model.choose($0, block: index) }
                        }
                    }
                    .padding(14)
                }
                Divider()
                footer(blocks: document.blocks.count)
            } else {
                ContentUnavailableView {
                    Label("Nothing to choose block by block", systemImage: "doc.questionmark")
                } description: {
                    Text(explanation)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .disabled(model.busy != nil)
    }

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(file.path)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Text(file.title).font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            ConflictFileActions(model: model, file: file)
            Button {
                model.selectedConflict = nil
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Back to the history")
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func footer(blocks: Int) -> some View {
        let chosen = model.choices.compactMap { $0 }.count
        return HStack {
            Text(blocks == 1 ? "\(chosen) of 1 conflict chosen" : "\(chosen) of \(blocks) conflicts chosen")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Resolve File") { model.resolveSelected() }
                .buttonStyle(.borderedProminent)
                .disabled(!model.canResolveSelected)
                .help("Write the file with the chosen sides and stage it")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var explanation: String {
        switch file.kind {
        case .deletedByUs, .deletedByThem:
            return "One side deleted this file and the other changed it. Keep the changed version or delete the file, with the buttons above."
        case .bothDeleted:
            return "Both sides removed this file, under different names. Delete it with the buttons above."
        case .addedByUs, .addedByThem:
            return "Only one side has this file, usually after a rename on the other. Keep it or delete it, with the buttons above."
        case .bothModified, .bothAdded:
            return "This file has no conflict blocks Ramal can show: it is binary, a link, very large, or its markers are gone. Use one side whole, or edit it and mark it resolved."
        }
    }
}

// MARK: One block

private struct ConflictBlockCard: View {
    let block: ConflictDocument.Block
    let index: Int
    let count: Int
    let choice: ConflictDocument.Choice?
    let progress: InProgress?
    let choose: (ConflictDocument.Choice) -> Void

    static let lineLimit = 200

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("Conflict \(index + 1) of \(count)").fontWeight(.medium)
                Text("line \(block.startLine)").foregroundStyle(.secondary)
                Spacer()
                Button(choice == .both ? "✓ Using Both" : "Use Both") { choose(.both) }
                    .controlSize(.small)
                    .help("Keep the lines of both sides, the left ones first")
            }
            .font(.callout)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)

            context(block.before)
            HStack(alignment: .top, spacing: 0) {
                side(.ours, lines: block.ours, label: block.oursLabel)
                Divider()
                side(.theirs, lines: block.theirs, label: block.theirsLabel)
            }
            .fixedSize(horizontal: false, vertical: true)
            context(block.after)
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.secondary.opacity(0.25)))
    }

    private func isUsed(_ side: ConflictSide) -> Bool {
        choice == .both || choice == (side == .ours ? .ours : .theirs)
    }

    private func side(_ side: ConflictSide, lines: [String], label: String) -> some View {
        let used = isUsed(side)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(side.title(during: progress)).font(.caption.weight(.semibold))
                    if !label.isEmpty {
                        Text(label)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(label)
                    }
                }
                Spacer(minLength: 4)
                Button(used && choice != .both ? "✓ Using This" : "Use This") { choose(side == .ours ? .ours : .theirs) }
                    .controlSize(.small)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(side.color.opacity(used ? 0.3 : 0.14))

            Group {
                if lines.isEmpty {
                    Text("No lines on this side").italic().foregroundStyle(.secondary)
                } else {
                    code(lines)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(side.color.opacity(used ? 0.16 : 0.06))
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        // Once the block has a choice, the side left out fades.
        .opacity(choice == nil || used ? 1 : 0.4)
    }

    private func code(_ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(lines.prefix(Self.lineLimit).map(Self.display).joined(separator: "\n"))
                .font(.system(size: 11.5, design: .monospaced))
                .textSelection(.enabled)
            if lines.count > Self.lineLimit {
                Text("… and \(lines.count - Self.lineLimit) more lines")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func context(_ lines: [String]) -> some View {
        if !lines.isEmpty {
            Text(lines.map(Self.display).joined(separator: "\n"))
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// A line as shown: without the `\r` of a Windows line ending.
    private static func display(_ line: String) -> String {
        line.hasSuffix("\r") ? String(line.dropLast()) : line
    }
}
