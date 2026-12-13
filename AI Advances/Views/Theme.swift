import SwiftUI
import Charts
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// What differs between the Mac app and the iPhone app, for the views both share.
enum Device {
    #if os(iOS)
    static let isPhone = true
    /// How you point at a chart mark: hover with a pointer on the Mac, tap on the iPhone.
    static let hover = "Tap"
    #else
    static let isPhone = false
    static let hover = "Hover"
    #endif

    /// Grid columns for cards: as many as fit on the Mac, one at a time on the iPhone.
    static func columns(minimum: CGFloat, spacing: CGFloat = 16) -> [GridItem] {
        isPhone ? [GridItem(.flexible(), spacing: spacing)] : [GridItem(.adaptive(minimum: minimum), spacing: spacing)]
    }
}

/// Side by side on the Mac, stacked on the iPhone.
struct AdaptiveStack<Content: View>: View {
    var alignment: VerticalAlignment = .center
    var spacing: CGFloat = 16
    @ViewBuilder var content: Content

    var body: some View {
        if Device.isPhone {
            VStack(alignment: .leading, spacing: spacing) { content }
        } else {
            HStack(alignment: alignment, spacing: spacing) { content }
        }
    }
}

/// A row of tags or legend items: one line on the Mac (as before), wrapping on the iPhone.
struct WrappingRow<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder var content: Content

    var body: some View {
        if Device.isPhone {
            FlowLayout(spacing: spacing) { content }
        } else {
            HStack(spacing: spacing) { content }
        }
    }
}

/// Lays items out in rows, wrapping to a new row when the next one doesn't fit (tags, legends).
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(subviews, width: proposal.width ?? .infinity)
        let width = rows.map { $0.width }.max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(subviews, width: bounds.width) {
            var x = bounds.minX
            for i in row.items {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row { var items: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func rows(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for (i, sub) in subviews.enumerated() {
            let size = sub.sizeThatFits(.unspecified)
            let needed = row.items.isEmpty ? size.width : row.width + spacing + size.width
            if !row.items.isEmpty && needed > width {
                rows.append(row)
                row = Row()
            }
            row.width = row.items.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.items.append(i)
        }
        if !row.items.isEmpty { rows.append(row) }
        return rows
    }
}

/// Chart colors: the validated categorical palette, stepped separately for light and dark.
enum Palette {
    private static func rgb(_ hex: UInt32) -> (CGFloat, CGFloat, CGFloat) {
        (CGFloat((hex >> 16) & 0xff) / 255, CGFloat((hex >> 8) & 0xff) / 255, CGFloat(hex & 0xff) / 255)
    }

    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        #if os(macOS)
        Color(nsColor: NSColor(name: nil) { appearance in
            let (r, g, b) = rgb(appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light)
            return NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
        })
        #else
        Color(uiColor: UIColor { traits in
            let (r, g, b) = rgb(traits.userInterfaceStyle == .dark ? dark : light)
            return UIColor(red: r, green: g, blue: b, alpha: 1)
        })
        #endif
    }

    static let series: [Color] = [
        dynamic(0x2a78d6, 0x3987e5), // blue
        dynamic(0xeb6834, 0xd95926), // orange
        dynamic(0x1baf7a, 0x199e70), // aqua
        dynamic(0xeda100, 0xc98500), // yellow
        dynamic(0xe87ba4, 0xd55181), // magenta
        dynamic(0x008300, 0x008300), // green
        dynamic(0x4a3aa7, 0x9085e9), // violet
        dynamic(0xe34948, 0xe66767), // red
    ]
    static let muted = dynamic(0x898781, 0x898781)
    /// Secondary text that keeps WCAG AA contrast on the card surface (the system .secondary doesn't).
    static let text2 = dynamic(0x52514e, 0xc3c2b7)
    static let grid = dynamic(0xe1e0d9, 0x2c2c2a)
    static let surface = dynamic(0xfcfcfb, 0x1a1a19)

    static func color(_ i: Int) -> Color { series[i % series.count] }
}

struct Card<Content: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                if let subtitle { Text(subtitle).font(.callout).foregroundStyle(Palette.text2) }
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.grid))
    }
}

struct StatTile: View {
    let label: String
    let value: String
    let detail: String
    var symbol: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(label, systemImage: symbol).font(.callout).foregroundStyle(Palette.text2)
            Text(value).font(.system(size: 26, weight: .semibold, design: .rounded)).monospacedDigit()
            Text(detail).font(.caption).foregroundStyle(Palette.text2).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 116, alignment: .topLeading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.grid))
    }
}

struct Tooltip: View {
    let title: String
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption.weight(.semibold))
            ForEach(lines, id: \.self) { Text($0).font(.caption).foregroundStyle(Palette.text2) }
        }
        .padding(8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.grid))
    }
}

/// Finds the plotted point nearest the pointer, for tooltips on scatter and line charts.
/// On the Mac it follows the pointer; on the iPhone a tap picks the nearest point and a tap
/// away from every point clears it.
struct HoverLayer<ID: Hashable, X: Plottable, Y: Plottable>: View {
    let proxy: ChartProxy
    let points: [(id: ID, x: X, y: Y)]
    @Binding var selection: ID?
    var radius: CGFloat = 36

    var body: some View {
        GeometryReader { geo in
            let surface = Rectangle().fill(.clear).contentShape(Rectangle())
            #if os(iOS)
            surface.gesture(SpatialTapGesture().onEnded { tap in
                let picked = nearest(to: tap.location, in: geo, radius: radius * 1.5)
                selection = picked == selection ? nil : picked
            })
            #else
            surface.onContinuousHover { phase in
                guard case .active(let loc) = phase else { selection = nil; return }
                selection = nearest(to: loc, in: geo, radius: radius)
            }
            #endif
        }
    }

    private func nearest(to loc: CGPoint, in geo: GeometryProxy, radius: CGFloat) -> ID? {
        guard let plot = proxy.plotFrame else { return nil }
        let origin = geo[plot].origin
        let p = CGPoint(x: loc.x - origin.x, y: loc.y - origin.y)
        var best: (ID, CGFloat)?
        for pt in points {
            guard let px = proxy.position(forX: pt.x), let py = proxy.position(forY: pt.y) else { continue }
            let d = hypot(px - p.x, py - p.y)
            if d < (best?.1 ?? radius) { best = (pt.id, d) }
        }
        return best?.0
    }
}

struct PageHeader: View {
    let title: String
    let summary: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(Device.isPhone ? .title.weight(.semibold) : .largeTitle.weight(.semibold))
            Text(summary).font(Device.isPhone ? .body : .title3).foregroundStyle(Palette.text2).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct Footnote: View {
    let text: String
    var body: some View {
        Text(text).font(.caption).foregroundStyle(Palette.text2).fixedSize(horizontal: false, vertical: true)
    }
}

extension View {
    /// Recessive axes and gridlines shared by every chart.
    func quietAxes() -> some View {
        self
            .chartXAxis {
                AxisMarks { _ in
                    AxisGridLine().foregroundStyle(Palette.grid)
                    AxisTick().foregroundStyle(Palette.grid)
                    AxisValueLabel().foregroundStyle(Palette.muted)
                }
            }
    }
}

func yearsAgo(_ n: Double, from now: Date = Date()) -> Date {
    now.addingTimeInterval(-n * 365.25 * 86_400)
}

/// Legend entry: the swatch carries the color, the text stays in normal ink.
struct LegendItem: View {
    let label: String
    let color: Color
    var line = false

    var body: some View {
        HStack(spacing: 5) {
            if line { Capsule().fill(color).frame(width: 14, height: 2.5) }
            else { Circle().fill(color).frame(width: 8, height: 8) }
            Text(label).foregroundStyle(Palette.text2)
        }
    }
}

/// Says when hand-researched content was last updated; turns into a warning once it's stale.
struct FreshnessNote: View {
    let freshness: Freshness
    let what: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            // Orange only on the icon and background; the text stays dark enough to read (AA contrast).
            Image(systemName: freshness.isStale ? "exclamationmark.triangle.fill" : "calendar")
                .foregroundStyle(freshness.isStale ? Palette.color(1) : Palette.text2)
                .accessibilityHidden(true)
            Text(freshness.sentence(what))
                .foregroundStyle(freshness.isStale ? Color.primary : Palette.text2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
        .padding(freshness.isStale ? 10 : 0)
        .background(freshness.isStale ? Palette.color(1).opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 8))
    }
}

extension View {
    /// Presents a chart to VoiceOver as one element with a plain-language description,
    /// instead of every mark separately.
    func chartSummary(_ text: String) -> some View {
        accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
            .accessibilityAddTraits(.isImage)
    }
}
