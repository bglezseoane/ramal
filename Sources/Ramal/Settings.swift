import AppKit
import RamalCore
import SwiftUI

enum Pref {
    static let manifestPath = "manifestPath"
    static let rootPath = "rootPath"
    static let delimiter = "delimiter"
    static let pathColumn = "pathColumn"
    static let urlColumn = "urlColumn"
    static let postClone = "postCloneCommand"
    static let openIn = "openInApp"
    static let dimUnderscore = "dimUnderscoreGroups"
    static let clonedOnly = "clonedOnly"
    static let hideSetAside = "overviewHidesUnderscoreGroups"
    static let openedRepos = "openedRepos"
}

/// The settings the model depends on, read from user defaults.
struct Config: Equatable {
    var manifestPath = ""
    var rootPath = ""
    /// Empty: detected from the manifest's header.
    var delimiter = ""
    var pathColumn = ""
    var urlColumn = ""
    var postClone = ""
    var openIn = "Terminal"

    static func load(_ defaults: UserDefaults = .standard) -> Config {
        var config = Config()
        config.manifestPath = defaults.string(forKey: Pref.manifestPath) ?? ""
        config.rootPath = defaults.string(forKey: Pref.rootPath) ?? ""
        config.delimiter = defaults.string(forKey: Pref.delimiter) ?? ""
        config.pathColumn = defaults.string(forKey: Pref.pathColumn) ?? ""
        config.urlColumn = defaults.string(forKey: Pref.urlColumn) ?? ""
        config.postClone = defaults.string(forKey: Pref.postClone) ?? ""
        config.openIn = defaults.string(forKey: Pref.openIn) ?? "Terminal"
        return config
    }

    /// Whether `other` reads a different catalog, so repos must be reloaded.
    /// The post-clone command and the "open in" app do not count.
    func catalogDiffers(from other: Config) -> Bool {
        (manifestPath, rootPath, delimiter, pathColumn, urlColumn)
            != (other.manifestPath, other.rootPath, other.delimiter, other.pathColumn, other.urlColumn)
    }

    var manifestURL: URL? {
        manifestPath.isEmpty ? nil : URL(fileURLWithPath: (manifestPath as NSString).expandingTildeInPath)
    }

    /// Folder the manifest paths are relative to: the chosen one, or the
    /// folder the manifest is in.
    var rootURL: URL? {
        rootPath.isEmpty
            ? manifestURL?.deletingLastPathComponent()
            : URL(fileURLWithPath: (rootPath as NSString).expandingTildeInPath)
    }

    var format: ManifestFormat {
        ManifestFormat(delimiter: delimiter.first, pathColumn: pathColumn, urlColumn: urlColumn)
    }
}

struct SettingsView: View {
    let model: AppModel

    @AppStorage(Pref.manifestPath) private var manifestPath = ""
    @AppStorage(Pref.rootPath) private var rootPath = ""
    @AppStorage(Pref.delimiter) private var delimiter = ""
    @AppStorage(Pref.pathColumn) private var pathColumn = ""
    @AppStorage(Pref.urlColumn) private var urlColumn = ""
    @AppStorage(Pref.postClone) private var postClone = ""
    @AppStorage(Pref.openIn) private var openIn = "Terminal"
    @AppStorage(Pref.dimUnderscore) private var dimUnderscore = true

    var body: some View {
        Form {
            Section {
                LabeledContent("Manifest file") {
                    PathField(path: $manifestPath, placeholder: "None chosen", directories: false)
                }
                LabeledContent("Root folder") {
                    PathField(path: $rootPath, placeholder: manifestPath.isEmpty ? "None chosen" : "The manifest’s folder", directories: true)
                }
            } header: {
                Text("Catalog")
            } footer: {
                Text("Without a manifest, Ramal lists the Git repositories it finds in the root folder, up to four folders down. A manifest is a delimited text file, such as a CSV, with a header row: each row is a repository, and its path is relative to the root folder.")
            }

            Section("Manifest columns") {
                Picker("Delimiter", selection: $delimiter) {
                    ForEach(delimiters, id: \.value) { Text($0.name).tag($0.value) }
                }
                Picker("Repository path", selection: $pathColumn) {
                    Text("First column").tag("")
                    ForEach(columns(including: pathColumn), id: \.self) { Text($0).tag($0) }
                }
                Picker("Remote URL", selection: $urlColumn) {
                    Text("Second column").tag("")
                    ForEach(columns(including: urlColumn), id: \.self) { Text($0).tag($0) }
                }
            }
            .disabled(manifestPath.isEmpty)

            Section {
                TextField("After cloning, run", text: $postClone, prompt: Text("Nothing"))
                    .font(.body.monospaced())
            } footer: {
                Text("A shell command run in each new clone. Write {COLUMN} to insert that column of the manifest row\(columnHint).")
            }

            Section("Interface") {
                TextField("Open repositories in", text: $openIn, prompt: Text("Terminal"))
                Toggle("Collapse and dim groups whose name starts with “_”", isOn: $dimUnderscore)
            }
        }
        .formStyle(.grouped)
        .frame(width: 560)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var delimiters: [(name: String, value: String)] {
        var all = [("Automatic", ""), ("Comma", ","), ("Semicolon", ";"), ("Tab", "\t"), ("Vertical bar", "|")]
        if !all.contains(where: { $0.1 == delimiter }) { all.append(("“\(delimiter)”", delimiter)) }
        return all
    }

    private func columns(including current: String) -> [String] {
        var names = model.header
        if !current.isEmpty, !names.contains(current) { names.append(current) }
        return names
    }

    private var columnHint: String {
        guard let example = model.header.last else { return "" }
        return ", for example {\(example)}"
    }
}

/// A path shown as text with a button to choose it from an open panel.
private struct PathField: View {
    @Binding var path: String
    let placeholder: String
    let directories: Bool

    var body: some View {
        HStack(spacing: 8) {
            Text(path.isEmpty ? placeholder : (path as NSString).abbreviatingWithTildeInPath)
                .foregroundStyle(path.isEmpty ? .secondary : .primary)
                .lineLimit(1)
                .truncationMode(.head)
                .frame(maxWidth: .infinity, alignment: .trailing)
            if !path.isEmpty {
                Button {
                    path = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tertiary)
                .help("Clear")
            }
            Button("Choose…") { choose() }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = !directories
        panel.canChooseDirectories = directories
        panel.allowsMultipleSelection = false
        // Keep the path as chosen: a manifest is often a symlink sitting next to the repos.
        panel.resolvesAliases = false
        if panel.runModal() == .OK, let url = panel.url {
            path = url.path
        }
    }
}
