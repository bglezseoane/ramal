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
    /// The working tree side when there is one, else the staged one.
    var kind: Kind { unstaged ?? staged ?? .modified }
    var title: String { title(of: kind) }

    var stagingTitle: String {
        guard staged != nil else { return "" }
        return unstaged == nil ? "staged" : "partly staged"
    }
}

/// The files with changes that are not committed.
struct ChangeList: View {
    @Bindable var model: RepoModel

    var body: some View {
        List(selection: $model.selectedChange) {
            Section(model.changes.count == 1 ? "1 uncommitted change" : "\(model.changes.count) uncommitted changes") {
                ForEach(model.changes) { file in
                    HStack(spacing: 6) {
                        Text(file.kind.letter)
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white)
                            .frame(width: 16, height: 16)
                            .background(file.kind.color, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        Text(file.path)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 8)
                        Text(file.stagingTitle)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .tag(file.path)
                    .listRowSeparator(.hidden)
                    .help(file.title)
                    .contextMenu {
                        Button("Open File") { model.openFile(file.path) }
                            .disabled(file.kind == .deleted)
                        Button("Copy Path") { model.copy(file.path) }
                    }
                }
            }
        }
        .listStyle(.inset)
        // As tall as its rows, up to a few: the history keeps the room.
        .frame(minHeight: 56, maxHeight: max(56, min(CGFloat(model.changes.count) * 28 + 44, 200)))
    }
}

/// What is not committed in one file.
struct ChangeDetail: View {
    let model: RepoModel
    let file: ChangedFile

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(file.path)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    Text(file.staged == nil ? file.title : file.title + ", " + file.stagingTitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button {
                    model.selectedChange = nil
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Close")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.bar)
            Divider()
            if let detail = model.changeDetail {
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
            } else {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}
