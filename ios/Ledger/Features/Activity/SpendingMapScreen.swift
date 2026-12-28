import MapKit
import SwiftUI

/// Where the money went, on Apple Maps. Every located purchase in the window,
/// clustered into bubbles sized by what was spent; the clustering re-runs as
/// you zoom, so a neighbourhood splits into its shops. Tap a bubble for what's
/// in it. Pins are stored to ~100 m — this is a map of places, not doorways.
struct SpendingMapScreen: View {
    let me: Me
    @State var query: PeriodQuery
    var onOpen: (PurchaseRef) -> Void = { _ in }

    @Environment(Session.self) private var session
    @Environment(\.ledgerAccent) private var accent
    @State private var page: PlacesPage?
    @State private var camera: MapCameraPosition = .automatic
    @State private var region: MKCoordinateRegion?
    @State private var selected: MapCluster?
    @State private var errorText: String?
    /// The bubbles whose names have room to be read; true where it goes above.
    @State private var named: [String: Bool] = [:]
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        MapReader { proxy in
            map
                .onMapCameraChange(frequency: .onEnd) { ctx in
                    region = ctx.region
                    place(proxy)
                }
        }
        .safeAreaInset(edge: .top) { periodBar }
        .overlay {
            if page != nil && clusters.isEmpty {
                Text("Nothing was pinned in \(page?.meta.label ?? "this period").")
                    .font(Typeface.body(16))
                    .foregroundStyle(Palette.ink2)
                    .padding(16)
                    .glassEffect(.regular, in: .rect(cornerRadius: 16))
            } else if let errorText {
                Text(errorText).font(Typeface.body(16)).padding(16)
                    .glassEffect(.regular, in: .rect(cornerRadius: 16))
            }
        }
        .navigationTitle("Map")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .task(id: query) { await load() }
        .sheet(item: $selected) { c in
            ClusterSheet(cluster: c, currency: page?.currency ?? me.workspace.currency) { ref in
                selected = nil
                onOpen(ref)
            } zoom: {
                selected = nil
                withAnimation(.smooth) { camera = .rect(c.mapRect.insetBy(dx: -c.mapRect.width * 0.6 - 400, dy: -c.mapRect.height * 0.6 - 400)) }
            }
            .presentationDetents([.fraction(0.4), .large])
            .presentationBackground(Palette.paper)
        }
    }

    private var map: some View {
        Map(position: $camera) {
            ForEach(clusters) { c in
                Annotation(c.title, coordinate: c.coordinate, anchor: .center) {
                    Button {
                        Haptics.tap()
                        selected = c
                    } label: {
                        Bubble(cluster: c, maxTotal: maxTotal, currency: page?.currency ?? me.workspace.currency)
                            .overlay(alignment: named[c.id] == true ? .top : .bottom) {
                                if let over = named[c.id] {
                                    Text(c.title)
                                        .font(Typeface.body(12, .semibold, relativeTo: .caption))
                                        .foregroundStyle(Palette.ink)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(Capsule().fill(Palette.paper.opacity(0.92)))
                                        .fixedSize()
                                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                        .alignmentGuide(over ? .top : .bottom) { over ? $0[.bottom] + 3 : $0[.top] - 3 }
                                        .accessibilityHidden(true)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(c.title), \(Format.money(c.totalMinor, page?.currency ?? "USD"))")
                }
                .annotationTitles(.hidden)
            }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControls {
            MapUserLocationButton()
            MapCompass()
            MapScaleView()
        }
    }

    /// A name is drawn by its bubble only where no bubble and no other name
    /// would cover it, the biggest spend choosing first.
    private func place(_ proxy: MapProxy) {
        let list = clusters
        let scale = UIFontMetrics(forTextStyle: .caption1).scaledValue(for: 1, compatibleWith:
            UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(min(typeSize, .xxxLarge))))
        let font = UIFont.systemFont(ofSize: 12 * scale, weight: .semibold)
        let pins = list.compactMap { c -> (MapCluster, CGRect)? in
            guard let p = proxy.convert(c.coordinate, to: .local) else { return nil }
            let d = Bubble.size(c.totalMinor, of: maxTotal)
            return (c, CGRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d))
        }
        var taken: [CGRect] = []
        var out: [String: Bool] = [:]
        for (c, pin) in pins {
            let width = (c.title as NSString).size(withAttributes: [.font: font]).width + 16
            // Under the bubble, or over it if something is in the way there.
            for over in [false, true] {
                let height = font.lineHeight + 4
                let label = CGRect(x: pin.midX - width / 2, y: over ? pin.minY - 3 - height : pin.maxY + 3, width: width, height: height)
                // A round bubble covers less than its square.
                let covered = pins.contains { $0.0.id != c.id && $0.1.insetBy(dx: $0.1.width * 0.08, dy: $0.1.width * 0.08).intersects(label) }
                if !covered && !taken.contains(where: { $0.intersects(label) }) {
                    taken.append(label)
                    out[c.id] = over
                    break
                }
            }
        }
        named = out
    }

    private var periodBar: some View {
        HStack(spacing: 4) {
            Button { step(page?.meta.prevQuery) } label: { Image(systemName: "chevron.left").frame(width: 40, height: 40) }
                .disabled(page?.meta.prevQuery == nil)
            Text(page?.meta.label ?? " ")
                .font(Typeface.display(17))
                .frame(minWidth: 140)
            Button { step(page?.meta.nextQuery) } label: { Image(systemName: "chevron.right").frame(width: 40, height: 40) }
                .disabled(page?.meta.nextQuery == nil)
        }
        .foregroundStyle(Palette.ink)
        .padding(.horizontal, 6)
        .glassEffect(.regular.interactive(), in: .capsule)
        .padding(.top, 6)
    }

    private func step(_ q: String?) {
        guard let q else { Haptics.warning(); return }
        Haptics.selection()
        query = PeriodQuery(raw: q)
    }

    // MARK: clustering

    private var maxTotal: Int { clusters.map(\.totalMinor).max() ?? 1 }

    /// Greedy distance clustering in screen-proportional space: biggest spend
    /// first, and anything closer than about a bubble's width joins it. Unlike
    /// a grid, two shops a block apart never straddle a cell line and overlap.
    /// Zooming changes the span, so bubbles merge out and split in.
    private var clusters: [MapCluster] {
        guard let points = page?.points, !points.isEmpty else { return [] }
        let span = region?.span ?? MKCoordinateSpan(latitudeDelta: 0.3, longitudeDelta: 0.3)
        // ~90 pt on a 400 pt-wide map, in each axis's own degrees.
        let rLat = max(span.latitudeDelta * 0.11, 0.0006)
        let rLng = max(span.longitudeDelta * 0.22, 0.0006)
        var groups: [(lat: Double, lng: Double, pts: [PlacesPage.Point])] = []
        for p in points.sorted(by: { $0.amountMinor > $1.amountMinor }) {
            if let i = groups.firstIndex(where: {
                let dy = ($0.lat - p.lat) / rLat, dx = ($0.lng - p.lng) / rLng
                return dx * dx + dy * dy < 1
            }) {
                groups[i].pts.append(p)
            } else {
                groups.append((p.lat, p.lng, [p]))
            }
        }
        return groups.map { g in MapCluster(id: g.pts.map(\.id).sorted().joined(separator: ","), points: g.pts) }
            .sorted { $0.totalMinor > $1.totalMinor }
    }

    private func load() async {
        guard let api = session.api else { return }
        do {
            let next: PlacesPage = try await api.get("places", query: query.items)
            page = next
            errorText = nil
            if let rect = MapCluster(id: "all", points: next.points).fittingRect {
                withAnimation(.smooth) { camera = .rect(rect) }
            }
        } catch is CancellationError {
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }
}

struct MapCluster: Identifiable, Hashable {
    let id: String
    let points: [PlacesPage.Point]

    var totalMinor: Int { points.reduce(0) { $0 + $1.amountMinor } }

    /// Spend-weighted centre, so a bubble sits where the money was.
    var coordinate: CLLocationCoordinate2D {
        let w = Double(max(totalMinor, 1))
        let lat = points.reduce(0.0) { $0 + $1.lat * Double(max($1.amountMinor, 0)) } / w
        let lng = points.reduce(0.0) { $0 + $1.lng * Double(max($1.amountMinor, 0)) } / w
        return totalMinor > 0 ? .init(latitude: lat, longitude: lng)
                              : .init(latitude: points[0].lat, longitude: points[0].lng)
    }

    /// The biggest place, and how many others share the bubble.
    var title: String {
        var byLabel: [String: Int] = [:]
        for p in points { byLabel[p.label ?? "Unnamed place", default: 0] += p.amountMinor }
        let top = byLabel.max { $0.value < $1.value }?.key ?? "Here"
        return byLabel.count > 1 ? "\(top) +\(byLabel.count - 1)" : top
    }

    /// The colour of whichever category spent most here.
    var color: String? {
        var byColor: [String: Int] = [:]
        for p in points { byColor[p.color ?? "", default: 0] += p.amountMinor }
        let top = byColor.max { $0.value < $1.value }?.key
        return top?.isEmpty == false ? top : nil
    }

    var mapRect: MKMapRect {
        points.map { MKMapPoint(CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lng)) }
            .reduce(MKMapRect.null) { $0.union(MKMapRect(origin: $1, size: .init(width: 1, height: 1))) }
    }

    var fittingRect: MKMapRect? {
        guard !points.isEmpty else { return nil }
        let r = mapRect
        let pad = max(r.width, r.height) * 0.25 + 1500
        return r.insetBy(dx: -pad, dy: -pad)
    }
}

/// A brass and enamel marker: area proportional to money, enamelled in its top
/// category's colour.
struct Bubble: View {
    let cluster: MapCluster
    let maxTotal: Int
    let currency: String

    var body: some View {
        let size = Self.size(cluster.totalMinor, of: maxTotal)
        Image("act-pin-\(renderTint(Palette.tint(cluster.color)))")
            .resizable()
            .overlay {
                Text(Self.short(cluster.totalMinor, currency))
                    .font(Typeface.display(size > 68 ? 15 : 12))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.6), radius: 1, y: 1)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(width: size * 0.68)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.35), radius: 3, y: 4)
    }

    static func size(_ minor: Int, of most: Int) -> CGFloat {
        46 + 48 * sqrt(CGFloat(max(minor, 0)) / CGFloat(max(most, 1)))
    }

    /// "$1.2k" on a small bubble rather than a truncated "$1,23…".
    static func short(_ minor: Int, _ currency: String) -> String {
        let full = Format.money(minor, currency)
        guard abs(minor) >= 100_000 else { return full }
        let symbol = full.filter { !$0.isNumber && $0 != "." && $0 != "," && $0 != "-" && !$0.isWhitespace }
        return "\(symbol)\(String(format: "%.1f", Double(minor) / 100_000))k"
    }
}

/// What's inside a bubble, as a sheet over the map.
struct ClusterSheet: View {
    let cluster: MapCluster
    let currency: String
    let open: (PurchaseRef) -> Void
    let zoom: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(cluster.points.sorted { $0.amountMinor > $1.amountMinor }) { p in
                        Button { open(PurchaseRef(id: p.id)) } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(p.itemName).font(Typeface.body(17, .medium)).foregroundStyle(Palette.ink)
                                    if let label = p.label {
                                        Text(p.inherited ? "\(label) · usual spot" : label)
                                            .font(Typeface.body(14)).foregroundStyle(Palette.ink3)
                                    }
                                }
                                Spacer()
                                Text(Format.money(p.amountMinor, currency))
                                    .font(Typeface.body(17, .medium)).monospacedDigit().foregroundStyle(Palette.ink)
                            }
                        }
                        .listRowBackground(Color.clear)
                    }
                } header: {
                    Overline(text: "\(cluster.points.count) \(cluster.points.count == 1 ? "purchase" : "purchases") · \(Format.money(cluster.totalMinor, currency))")
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .navigationTitle(cluster.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if cluster.points.count > 1 {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { zoom() } label: { Label("Zoom in", systemImage: "plus.magnifyingglass") }
                    }
                }
            }
        }
    }
}
