import RamalCore
import SwiftUI

/// The piece of the commit graph that belongs to one row.
struct GraphCell: View {
    let row: GraphRow
    let lanes: Int

    var body: some View {
        Canvas { context, size in
            let middle = size.height / 2
            let node = CGPoint(x: x(row.lane), y: middle)
            let stroke = StrokeStyle(lineWidth: 1.6, lineCap: .round)

            for lane in row.passing {
                var path = Path()
                path.move(to: CGPoint(x: x(lane), y: 0))
                path.addLine(to: CGPoint(x: x(lane), y: size.height))
                context.stroke(path, with: .color(Theme.lane(lane)), style: stroke)
            }
            for lane in row.incoming {
                context.stroke(curve(from: CGPoint(x: x(lane), y: 0), to: node), with: .color(Theme.lane(lane)), style: stroke)
            }
            for lane in row.outgoing {
                context.stroke(curve(from: node, to: CGPoint(x: x(lane), y: size.height)), with: .color(Theme.lane(lane)), style: stroke)
            }

            let radius: CGFloat = row.commit.parents.count > 1 ? 3.2 : 4
            let dot = Path(ellipseIn: CGRect(x: node.x - radius, y: node.y - radius, width: radius * 2, height: radius * 2))
            let color = Theme.lane(row.lane)
            if row.commit.parents.count > 1 {
                // Merges are drawn hollow.
                context.fill(dot, with: .color(Color(nsColor: .textBackgroundColor)))
                context.stroke(dot, with: .color(color), lineWidth: 1.8)
            } else {
                context.fill(dot, with: .color(color))
            }
        }
        .frame(width: CGFloat(lanes) * Theme.laneWidth, height: Theme.rowHeight)
        .clipped()
    }

    private func x(_ lane: Int) -> CGFloat {
        CGFloat(lane) * Theme.laneWidth + Theme.laneWidth / 2
    }

    /// A straight line within a lane, an S-curve across lanes.
    private func curve(from start: CGPoint, to end: CGPoint) -> Path {
        var path = Path()
        path.move(to: start)
        if start.x == end.x {
            path.addLine(to: end)
        } else {
            let middle = (start.y + end.y) / 2
            path.addCurve(to: end, control1: CGPoint(x: start.x, y: middle), control2: CGPoint(x: end.x, y: middle))
        }
        return path
    }
}

struct CommitRow: View {
    let row: GraphRow
    let lanes: Int
    let refs: [Branch]
    let tags: [Tag]
    let selected: Bool

    /// Labels shown before the rest collapse into "+n".
    private static let labelLimit = 2

    var body: some View {
        let labels = self.labels
        HStack(spacing: 8) {
            GraphCell(row: row, lanes: lanes)
            ForEach(labels.prefix(Self.labelLimit)) { label in
                RefTag(label: label)
                    .frame(maxWidth: 180)
                    .fixedSize()
            }
            if labels.count > Self.labelLimit {
                Text("+\(labels.count - Self.labelLimit)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .help(labels.dropFirst(Self.labelLimit).map(\.name).joined(separator: "\n"))
            }
            // The subject takes what the fixed columns leave.
            Text(row.commit.subject)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(row.commit.author)
                .lineLimit(1)
                .foregroundStyle(.secondary)
                .frame(width: 120, alignment: .trailing)
            Text(row.commit.date.relative)
                .lineLimit(1)
                .foregroundStyle(.secondary)
                .frame(width: 96, alignment: .trailing)
            Text(row.commit.shortHash)
                .font(.callout.monospaced())
                .foregroundStyle(.tertiary)
                .fixedSize()
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .frame(height: Theme.rowHeight)
        .background(selected ? Color.accentColor.opacity(0.18) : Color.clear)
        .contentShape(Rectangle())
    }

    /// The checked-out branch first, then local ones, then tags, then remote ones.
    private var labels: [RefLabel] {
        (refs.map(RefLabel.init) + tags.map(RefLabel.init)).sorted { ($0.kind, $0.name) < ($1.kind, $1.name) }
    }
}
