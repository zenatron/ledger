import MapKit
import SwiftUI

/// One purchase, front-page style: the amount as the headline, the decision
/// one tap away, then the details as ruled lines and the history beneath.
struct PurchaseDetailScreen: View {
    let id: String
    /// The row it was opened from, for an instant first paint; nil from a notification.
    var initial: PurchaseItem?
    let me: Me
    var onDecided: () -> Void = {}

    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var detail: PurchaseDetail?
    @State private var errorText: String?
    @State private var busy = false
    @State private var askDeny = false
    @State private var denyReason = ""
    @State private var decided = 0
    @State private var viewing: PurchaseDetail.Image?

    /// Only read once `loadedItem` is non-nil (see body).
    private var item: PurchaseItem { loadedItem! }
    private var loadedItem: PurchaseItem? { detail?.item ?? initial }

    var body: some View {
        Group {
            if loadedItem != nil {
                content
            } else if let errorText {
                Text(errorText)
                    .font(Typeface.body(16))
                    .foregroundStyle(Palette.ink3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .paperBackground()
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .onChange(of: Push.shared.arrivals) { Task { await load() } }
        .onChange(of: Connectivity.shared.reconnects) { Task { await load() } }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                badge
                Text(Format.money(item.amountMinor, item.currency))
                    .font(Typeface.display(64))
                    .monospacedDigit()
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .padding(.top, 14)
                    .contentTransition(.numericText())
                    .contextMenu {
                        Button {
                            UIPasteboard.general.string = Format.money(item.amountMinor, item.currency)
                            Haptics.tap()
                        } label: { Label("Copy amount", systemImage: "doc.on.doc") }
                        ShareLink(item: "\(item.itemName) · \(Format.money(item.amountMinor, item.currency))") {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                    }
                Text(item.itemName)
                    .font(Typeface.body(22, .medium))
                    .foregroundStyle(Palette.ink)
                    .padding(.top, 6)
                Text(byline)
                    .font(Typeface.body(16))
                    .foregroundStyle(Palette.ink3)
                    .padding(.top, 4)

                if item.state == .pendingApproval && item.canDecide && me.canApprove {
                    decisionButtons.padding(.top, 24)
                }

                if let errorText {
                    Text(errorText)
                        .font(Typeface.body(15))
                        .foregroundStyle(Palette.deny)
                        .padding(.top, 12)
                }

                if let detail, !detail.images.isEmpty {
                    photos(detail.images).padding(.top, 24)
                }

                Overline(text: "Details").padding(.top, 28).padding(.bottom, 4)
                Rule()
                detailRow("Requested by", item.requester.name)
                if let merchant = item.merchantName { detailRow("From", merchant) }
                if let place = detail?.place?.label ?? item.placeLabel { detailRow("Where", place) }
                detailRow("Category", item.category.map { [$0.icon, $0.name].compactMap { $0 }.joined(separator: " ") } ?? "Uncategorized")
                if let detail, item.state == .pendingApproval, !detail.approvers.isEmpty {
                    detailRow("Waiting on", Self.orList(detail.approvers.map { $0.memberId == me.member.id ? "you" : $0.name }))
                }
                if let detail, let final = detail.finalAmountMinor, final != detail.requestedAmountMinor {
                    detailRow("Asked for", Format.money(detail.requestedAmountMinor, item.currency))
                }
                if item.sealed, let until = item.sealedUntil {
                    detailRow("Gift", "Hidden until \(Format.day(until))")
                }
                if let note = item.note, !note.isEmpty {
                    Text(note)
                        .font(Typeface.body(17))
                        .foregroundStyle(Palette.ink2)
                        .padding(.vertical, 14)
                    Rule()
                }

                if let place = detail?.place {
                    PlaceMap(place: place)
                        .padding(.top, 24)
                }

                if let history = detail?.history, !history.isEmpty {
                    Overline(text: "History").padding(.top, 28).padding(.bottom, 8)
                    ForEach(Array(history.enumerated()), id: \.offset) { _, e in
                        historyRow(e)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 40)
        }
        .refreshable { await load() }
        .fullScreenCover(item: $viewing) { img in PhotoViewer(blobId: img.blobId) }
        .sensoryFeedback(.success, trigger: decided)
        .alert("Deny this request?", isPresented: $askDeny) {
            TextField("Reason (optional)", text: $denyReason)
            Button("Deny", role: .destructive) { Task { await decide(approve: false) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(item.requester.name) will see your reason and can appeal.")
        }
    }

    // MARK: pieces

    private var badge: some View {
        let (text, color) = badgeContent
        return Text(text.uppercased())
            .font(Typeface.body(13, .semibold, relativeTo: .caption))
            .tracking(1.6)
            .foregroundStyle(color)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Capsule().fill(color.opacity(0.14)))
            .padding(.top, 12)
    }

    private var badgeContent: (String, Color) {
        switch item.state {
        case .pendingApproval:
            guard let since = item.requestedAt else { return ("Waiting", Palette.pending) }
            let stale = Date.now.timeIntervalSince(since) > Double(me.workspace.staleAfterHours) * 3600
            return ("Waiting\(stale ? " · stale" : "") · \(Format.age(since: since))", Palette.pending)
        case .approved: return ("Approved · not bought yet", Palette.approve)
        case .denied: return ("Denied", Palette.deny)
        case .completed: return ("Bought · \(Format.day(item.at))", Palette.ink3)
        case .cancelled: return ("Cancelled", Palette.ink4)
        case .refunded: return ("Refunded", Palette.info)
        case .held: return ("Sleeping on it", Palette.seal)
        case .draft: return ("Draft", Palette.ink4)
        }
    }

    private var byline: String {
        let verb = item.state == .completed && item.requestedAt == nil ? "Logged by" : "Requested by"
        return "\(verb) \(item.requester.name)"
    }

    private var decisionButtons: some View {
        HStack(spacing: 12) {
            Button {
                Task { await decide(approve: true) }
            } label: {
                Label("Approve", systemImage: "checkmark")
            }
            .buttonStyle(InkButtonStyle())
            Button("Deny") {
                denyReason = ""
                askDeny = true
            }
            .buttonStyle(OutlineButtonStyle(tint: Palette.deny))
        }
        .disabled(busy)
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).foregroundStyle(Palette.ink3)
                Spacer(minLength: 16)
                Text(value).foregroundStyle(Palette.ink).multilineTextAlignment(.trailing)
            }
            .font(Typeface.body(17))
            .padding(.vertical, 14)
            Rule()
        }
    }

    private func historyRow(_ e: PurchaseDetail.Event) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Circle()
                .fill(color(for: e.toState))
                .frame(width: 8, height: 8)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
            VStack(alignment: .leading, spacing: 2) {
                Text([Format.historyVerb(e.toState), e.actorName].compactMap { $0 }.joined(separator: " · "))
                    .font(Typeface.body(16))
                    .foregroundStyle(Palette.ink)
                if let reason = e.reason, !reason.isEmpty {
                    Text("“\(reason)”")
                        .font(Typeface.body(15))
                        .foregroundStyle(Palette.ink3)
                }
            }
            Spacer()
            Text(e.at.formatted(.dateTime.month(.abbreviated).day().hour().minute()))
                .font(Typeface.body(14))
                .foregroundStyle(Palette.ink4)
        }
        .padding(.vertical, 8)
    }

    private func photos(_ images: [PurchaseDetail.Image]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(images, id: \.blobId) { img in
                    Button { viewing = img } label: {
                        AuthedImage(blobId: img.thumbBlobId)
                            .frame(width: 140, height: 140 * CGFloat(img.height) / CGFloat(max(img.width, 1)))
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Photo. Double-tap to enlarge.")
                }
            }
        }
    }

    private func color(for state: PurchaseState) -> Color {
        switch state {
        case .pendingApproval: Palette.pending
        case .approved, .completed: Palette.approve
        case .denied: Palette.deny
        case .held: Palette.seal
        case .refunded: Palette.info
        default: Palette.ink4
        }
    }

    static func orList(_ names: [String]) -> String {
        switch names.count {
        case 0: ""
        case 1: names[0]
        default: names.dropLast().joined(separator: ", ") + " or " + names.last!
        }
    }

    // MARK: actions

    private func load() async {
        guard let api = session.api else { return }
        do {
            detail = try await api.get("purchases/\(id)")
            errorText = nil
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }

    private func decide(approve: Bool) async {
        guard let api = session.api else { return }
        busy = true
        defer { busy = false }
        do {
            let reason = denyReason.trimmingCharacters(in: .whitespaces)
            let _: Decision = try await api.post(
                "purchases/\(id)/\(approve ? "approve" : "deny")",
                body: approve || reason.isEmpty ? nil : ["reason": reason])
            if approve { decided += 1 } else { Haptics.warning() }
            onDecided()
            await load()
        } catch {
            Haptics.error()
            session.handle(error)
            errorText = error.localizedDescription
        }
    }
}

/// Where the money was spent, on Apple Maps. Pins are stored to about 100 m,
/// so this is a neighbourhood, not a doorway — the camera stays pulled back.
struct PlaceMap: View {
    let place: PurchaseDetail.Place

    private var mapItem: MKMapItem {
        let item = MKMapItem(location: CLLocation(latitude: place.lat, longitude: place.lng), address: nil)
        item.name = place.label
        return item
    }

    var body: some View {
        let coord = CLLocationCoordinate2D(latitude: place.lat, longitude: place.lng)
        Map(initialPosition: .region(MKCoordinateRegion(
            center: coord, latitudinalMeters: 900, longitudinalMeters: 900))) {
            Marker(place.label ?? "Here", systemImage: "bag.fill", coordinate: coord)
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        .allowsHitTesting(false)
        .frame(height: 180)
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contextMenu {
            Button { mapItem.openInMaps() } label: { Label("Open in Maps", systemImage: "map") }
            Button {
                mapItem.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDefault])
            } label: { Label("Directions", systemImage: "arrow.triangle.turn.up.right.diamond") }
            Button {
                UIPasteboard.general.string = String(format: "%.3f, %.3f", place.lat, place.lng)
                Haptics.tap()
            } label: { Label("Copy coordinates", systemImage: "doc.on.doc") }
        }
        .onTapGesture { mapItem.openInMaps() }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Palette.hairline, lineWidth: 1)
        )
        .accessibilityLabel("Map of \(place.label ?? "where this was bought")")
    }
}

extension PurchaseDetail.Image: Identifiable {
    var id: String { blobId }
}

/// A photo full screen: pinch to zoom, double-tap to toggle, swipe down to close.
struct PhotoViewer: View {
    let blobId: String
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1
    @State private var base: CGFloat = 1
    @State private var offset: CGSize = .zero

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            AuthedImage(blobId: blobId, fit: true)
                .scaleEffect(scale)
                .offset(offset)
                .gesture(
                    MagnifyGesture()
                        .onChanged { scale = max(1, min(base * $0.magnification, 5)) }
                        .onEnded { _ in base = scale; if scale == 1 { Haptics.tap() } }
                )
                .simultaneousGesture(
                    DragGesture()
                        .onChanged { v in offset = scale > 1 ? v.translation : CGSize(width: 0, height: max(0, v.translation.height)) }
                        .onEnded { v in
                            if scale == 1 && v.translation.height > 120 { dismiss() }
                            else if scale == 1 { withAnimation(.snappy) { offset = .zero } }
                        }
                )
                .onTapGesture(count: 2) {
                    Haptics.tap()
                    withAnimation(.snappy) {
                        scale = scale > 1 ? 1 : 2.5
                        base = scale
                        offset = .zero
                    }
                }
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44)
            }
            .buttonStyle(.glass)
            .padding()
            .accessibilityLabel("Close")
        }
        .statusBarHidden()
    }
}
