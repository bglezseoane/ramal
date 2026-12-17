import RamalCore
import SwiftUI

enum Theme {
    static let rowHeight: CGFloat = 26
    static let laneWidth: CGFloat = 14
    /// Lanes drawn before the graph column stops growing.
    static let maxLanes = 12

    private static let laneColors: [Color] = [.blue, .purple, .orange, .green, .pink, .teal, .indigo, .brown, .mint, .red]

    static func lane(_ index: Int) -> Color {
        laneColors[index % laneColors.count]
    }
}

extension AttentionState {
    var color: Color {
        switch self {
        case .uncommitted: return .yellow
        case .ahead: return .blue
        case .behind: return .orange
        case .diverged: return .purple
        case .noUpstream: return .gray
        case .upstreamGone: return .red
        }
    }

    var symbol: String { kind.symbol }

    /// Count shown next to the symbol in compact badges.
    var count: String {
        switch self {
        case .uncommitted(let n), .ahead(let n), .behind(let n): return "\(n)"
        case .diverged(let ahead, let behind): return "\(ahead)·\(behind)"
        case .noUpstream, .upstreamGone: return ""
        }
    }

    var label: String {
        switch self {
        case .uncommitted(let n): return "\(n) uncommitted"
        case .ahead(let n): return "\(n) to push"
        case .behind(let n): return "\(n) to pull"
        case .diverged(let ahead, let behind): return "diverged · \(ahead) ahead, \(behind) behind"
        case .noUpstream: return "no upstream"
        case .upstreamGone: return "upstream gone"
        }
    }
}

extension AttentionState.Kind {
    var title: String {
        switch self {
        case .uncommitted: return "Uncommitted"
        case .diverged: return "Diverged"
        case .ahead: return "To push"
        case .behind: return "To pull"
        case .upstreamGone: return "Upstream gone"
        case .noUpstream: return "No upstream"
        }
    }

    var symbol: String {
        switch self {
        case .uncommitted: return "pencil"
        case .diverged: return "arrow.up.arrow.down"
        case .ahead: return "arrow.up"
        case .behind: return "arrow.down"
        case .upstreamGone: return "xmark.icloud"
        case .noUpstream: return "icloud.slash"
        }
    }

    var color: Color {
        switch self {
        case .uncommitted: return .yellow
        case .diverged: return .purple
        case .ahead: return .blue
        case .behind: return .orange
        case .upstreamGone: return .red
        case .noUpstream: return .gray
        }
    }
}

/// A branch state: compact (`↑2`) for lists, or a labelled capsule.
struct StateBadge: View {
    let state: AttentionState
    var verbose = false

    var body: some View {
        if verbose {
            HStack(spacing: 4) {
                Image(systemName: state.symbol).font(.system(size: 9, weight: .bold))
                Text(state.label)
            }
            .font(.callout)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .foregroundStyle(state.color)
            .background(state.color.opacity(0.14), in: Capsule())
        } else {
            HStack(spacing: 1) {
                Image(systemName: state.symbol).font(.system(size: 8, weight: .bold))
                if !state.count.isEmpty {
                    Text(state.count).font(.caption.monospacedDigit())
                }
            }
            .foregroundStyle(state.color)
            .help(state.label)
        }
    }
}

/// A branch or tag pointing at a commit in the graph.
struct RefLabel: Identifiable {
    /// In display order.
    enum Kind: Int, Comparable {
        case head, local, tag, remote
        static func < (a: Kind, b: Kind) -> Bool { a.rawValue < b.rawValue }
    }

    let id: String
    let name: String
    let kind: Kind

    init(_ branch: Branch) {
        id = branch.ref
        name = branch.name
        kind = branch.isHead ? .head : (branch.isRemote ? .remote : .local)
    }

    init(_ tag: Tag) {
        id = tag.ref
        name = tag.name
        kind = .tag
    }
}

/// The label of a branch or tag pointing at a commit in the graph.
struct RefTag: View {
    let label: RefLabel

    var body: some View {
        HStack(spacing: 3) {
            switch label.kind {
            case .head: Image(systemName: "checkmark").font(.system(size: 8, weight: .heavy))
            case .remote: Image(systemName: "cloud").font(.system(size: 8, weight: .semibold))
            case .tag: Image(systemName: "tag").font(.system(size: 8, weight: .semibold))
            case .local: EmptyView()
            }
            Text(label.name).lineLimit(1).truncationMode(.middle)
        }
        .font(.caption.weight(.medium))
        .padding(.horizontal, 6)
        .padding(.vertical, 1.5)
        .foregroundStyle(foreground)
        .background(background, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }

    private var foreground: Color {
        switch label.kind {
        case .head: return .white
        case .local: return .accentColor
        case .tag: return .orange
        case .remote: return .secondary
        }
    }

    private var background: Color {
        switch label.kind {
        case .head: return .accentColor
        case .local: return Color.accentColor.opacity(0.14)
        case .tag: return Color.orange.opacity(0.14)
        case .remote: return Color.secondary.opacity(0.14)
        }
    }
}

/// A quiet strip across a pane: banners, errors, footers.
struct Bar<Content: View>: View {
    let tint: Color
    @ViewBuilder var content: Content

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) { content }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tint.opacity(0.12))
            .overlay(alignment: .bottom) { Divider() }
    }
}

extension Date {
    /// "3 days ago"; empty for unknown dates. In English, like the rest of the interface.
    var relative: String {
        self == .distantPast ? "" : formatted(.relative(presentation: .named, unitsStyle: .wide).locale(Locale(identifier: "en")))
    }
}
