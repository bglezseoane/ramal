#if DEBUG
import AppKit
import RamalCore

/// Debug builds only: `Ramal -snapshot out.png [-select repo/path] [-commit YES]
/// [-change YES [-message text [-write YES]]]
/// [-palette YES [-paletteQuery text]] [-resolve ours|theirs|both [-write YES]]
/// [-open folder] [-snapshotDelay 6]` draws the window
/// into a PNG and exits.
/// It is how the interface gets looked at on machines where the screen
/// cannot be captured.
@MainActor
enum DebugSnapshot {
    static func schedule(_ model: AppModel) {
        let defaults = UserDefaults.standard
        guard let path = defaults.string(forKey: "snapshot") else { return }
        let delay = defaults.double(forKey: "snapshotDelay") > 0 ? defaults.double(forKey: "snapshotDelay") : 7

        DispatchQueue.main.asyncAfter(deadline: .now() + delay * 0.5) {
            if let select = defaults.string(forKey: "select") { model.selection = .repo(select) }
            if let open = defaults.string(forKey: "open") {
                Task { await model.open(external: [URL(fileURLWithPath: open)]) }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay * 0.8) {
            if defaults.bool(forKey: "commit"), let repo = model.repoModel {
                repo.selectedCommit = repo.rows.first?.id
            }
            if defaults.bool(forKey: "change"), let repo = model.repoModel {
                repo.changesSelected = true
                if let file = repo.changes.first {
                    repo.toggle(ChangeKey(path: file.path, staged: file.unstaged == nil))
                }
                if let message = defaults.string(forKey: "message") {
                    repo.draft = message
                    if defaults.bool(forKey: "write") { repo.commit() }
                }
            }
            if defaults.bool(forKey: "palette") { model.paletteShown = true }
            if let repo = model.repoModel, let pick = defaults.string(forKey: "resolve") {
                let choice: ConflictDocument.Choice = pick == "ours" ? .ours : pick == "theirs" ? .theirs : .both
                for block in repo.choices.indices { repo.choose(choice, block: block) }
                if defaults.bool(forKey: "write") { repo.resolveSelected() }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let view = window.contentView?.superview ?? window.contentView,
                  let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
            else { exit(1) }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            exit(0)
        }
    }
}
#endif
