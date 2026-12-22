import SwiftUI
import UIKit

/// Haptics for the moments SwiftUI's `.sensoryFeedback` can't reach — inside a
/// context-menu action, after an async call returns. Each one marks a state
/// change, never decoration: money moved, a decision landed, a value snapped.
enum Haptics {
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
    static func error() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
    static func selection() { UISelectionFeedbackGenerator().selectionChanged() }
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func thud() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
}

extension Palette {
    /// A category or bucket colour from the server, or the palette's quiet tone.
    static func tint(_ hex: String?) -> Color {
        guard let hex, let ui = UIColor(hexString: hex) else { return ink4 }
        return Color(ui)
    }
}

/// What a hold on a purchase can do. The caller supplies whichever apply.
struct PurchaseMenuActions {
    var approve: ((PurchaseItem) -> Void)?
    var deny: ((PurchaseItem) -> Void)?
    /// Open a filtered ledger (same category, same place…).
    var show: ((LedgerFilter) -> Void)?
}

extension View {
    /// Long-press a purchase: a preview card, the decision if it's yours to
    /// make, copy and share, and "more like this" jumps into a filtered ledger.
    /// The thing a PWA can't do — there a long press just selects text.
    func purchaseContextMenu(_ item: PurchaseItem, me: Me, actions: PurchaseMenuActions) -> some View {
        contextMenu {
            if item.state == .pendingApproval, item.canDecide, me.canApprove {
                if let approve = actions.approve {
                    Button { approve(item) } label: { Label("Approve", systemImage: "checkmark.circle") }
                }
                if let deny = actions.deny {
                    Button(role: .destructive) { deny(item) } label: { Label("Deny…", systemImage: "xmark.circle") }
                }
                Divider()
            }
            Button {
                UIPasteboard.general.string = Format.money(item.amountMinor, item.currency)
                Haptics.tap()
            } label: { Label("Copy amount", systemImage: "doc.on.doc") }
            ShareLink(item: "\(item.itemName) · \(Format.money(item.amountMinor, item.currency)) · \(Format.day(item.at))") {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            if let show = actions.show {
                Divider()
                if let cat = item.category, let name = cat.name {
                    Button {
                        show(LedgerFilter(title: name, subtitle: "All purchases",
                                          items: [.init(name: "category", value: cat.id)]))
                    } label: { Label("More in \(name)", systemImage: "square.grid.2x2") }
                }
                if let place = item.merchantName {
                    Button {
                        show(LedgerFilter(title: place, subtitle: "All purchases",
                                          items: [.init(name: "q", value: place)]))
                    } label: { Label("More from \(place)", systemImage: "storefront") }
                }
                Button {
                    show(LedgerFilter(title: item.requester.name, subtitle: "All purchases",
                                      items: [.init(name: "member", value: item.requester.memberId)]))
                } label: { Label("Everything by \(item.requester.name)", systemImage: "person") }
            }
        } preview: {
            PurchasePreview(item: item)
        }
    }
}

/// The card a hold lifts out of the list: the purchase at a glance.
struct PurchasePreview: View {
    let item: PurchaseItem

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                CategoryTile(emoji: item.category?.icon, size: 40)
                Spacer()
                if let label = Format.stateLabel(item.state) {
                    Overline(text: label, color: Palette.pending)
                }
            }
            Text(Format.money(item.amountMinor, item.currency))
                .font(Typeface.display(40))
                .monospacedDigit()
                .foregroundStyle(Palette.ink)
            Text(item.itemName)
                .font(Typeface.body(18, .medium))
                .foregroundStyle(Palette.ink)
            Text([item.requester.name, item.merchantName ?? item.placeLabel, Format.day(item.at)]
                .compactMap { $0 }.joined(separator: " · "))
                .font(Typeface.body(15))
                .foregroundStyle(Palette.ink3)
            if let note = item.note, !note.isEmpty {
                Text(note)
                    .font(Typeface.body(15))
                    .foregroundStyle(Palette.ink2)
                    .lineLimit(3)
            }
        }
        .padding(20)
        .frame(width: 320, alignment: .leading)
        .background(Palette.paper)
    }
}
