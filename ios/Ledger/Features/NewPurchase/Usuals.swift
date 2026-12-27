import SwiftUI

/// Something bought before, ready to be bought again.
struct Usual: Identifiable, Equatable {
    let itemName: String
    let merchantName: String?
    let category: PurchaseItem.Category?
    /// What it cost last time.
    let amountMinor: Int
    var times = 1

    var id: String { Self.key(itemName, merchantName) }
    static func key(_ item: String, _ merchant: String?) -> String { "\(item.lowercased())|\(merchant?.lowercased() ?? "")" }

    /// The most often bought first, then the most recent. Refunds, standing
    /// charges and anything sealed (it may be a surprise) stay out.
    static func from(_ entries: [LedgerEntry]) -> [Usual] {
        var found: [String: Usual] = [:]
        var order: [String] = []
        for case .purchase(let p) in entries
        where !p.isRefund && !p.recurring && !p.sealed && p.amountMinor > 0 && p.state == .completed {
            let key = key(p.itemName, p.merchantName)
            if found[key] != nil {
                found[key]?.times += 1
            } else {
                found[key] = Usual(itemName: p.itemName, merchantName: p.merchantName, category: p.category, amountMinor: p.amountMinor)
                order.append(key)
            }
        }
        return order.enumerated()
            .sorted { a, b in
                let (x, y) = (found[a.element]!.times, found[b.element]!.times)
                return x == y ? a.offset < b.offset : x > y
            }
            .compactMap { found[$0.element] }
    }

    func matches(_ typed: String) -> Bool {
        typed.isEmpty || [itemName, merchantName ?? ""].contains { name in
            name.localizedStandardContains(typed)
        }
    }
}

/// What you usually buy, above the keyboard: a tap writes the slip. It narrows
/// as you type.
struct UsualsStrip: View {
    let usuals: [Usual]
    let currency: String
    let onSay: () -> Void
    let onPick: (Usual) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    Button(action: onSay) {
                        HStack(spacing: 6) {
                            HarmonyFace(size: 28)
                            Text("Say it")
                        }
                        .modifier(StripChip())
                    }
                    .accessibilityHint("Describe it in a sentence and the slip fills in")
                    ForEach(usuals) { u in
                        Button { onPick(u) } label: {
                            HStack(spacing: 8) {
                                ServiceMark(label: ServiceMark.known(u.merchantName, u.itemName), emoji: u.category?.icon, symbol: "bag",
                                            tint: u.category?.color.map { Palette.tint($0) }, size: 28)
                                Text(u.itemName).lineLimit(1)
                                Text(Format.money(u.amountMinor, currency)).foregroundStyle(Palette.ink3).monospacedDigit()
                            }
                            .modifier(StripChip())
                        }
                        .accessibilityLabel("\(u.itemName)\(u.merchantName.map { ", \($0)" } ?? ""), \(Format.money(u.amountMinor, currency)) last time")
                        .accessibilityHint("Fills in the slip")
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)
            }
        }
        .scrollClipDisabled()
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.vertical, 8)
    }

    private struct StripChip: ViewModifier {
        func body(content: Content) -> some View {
            content
                .font(Typeface.body(15, .medium))
                .foregroundStyle(Palette.ink)
                .padding(.leading, 8)
                .padding(.trailing, 14)
                .frame(minHeight: 44)
                .glassEffect(.regular.interactive(), in: .capsule)
        }
    }
}
