import SwiftUI

/// Till paper: square at the top, torn along the bottom.
nonisolated struct SlipShape: Shape {
    var tooth: CGFloat = 9

    func path(in r: CGRect) -> Path {
        let teeth = max(1, Int((r.width / (tooth * 1.6)).rounded()))
        let step = r.width / CGFloat(teeth)
        let top = min(6, r.height / 2)
        return Path { p in
            p.move(to: CGPoint(x: r.minX, y: r.maxY - tooth))
            p.addLine(to: CGPoint(x: r.minX, y: r.minY + top))
            p.addQuadCurve(to: CGPoint(x: r.minX + top, y: r.minY), control: CGPoint(x: r.minX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX - top, y: r.minY))
            p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY + top), control: CGPoint(x: r.maxX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - tooth))
            for i in (0..<teeth).reversed() {
                p.addLine(to: CGPoint(x: r.minX + (CGFloat(i) + 0.5) * step, y: r.maxY))
                p.addLine(to: CGPoint(x: r.minX + CGFloat(i) * step, y: r.maxY - tooth))
            }
            p.closeSubpath()
        }
    }
}

/// The printed dashes between a slip's parts.
struct SlipRule: View {
    var body: some View {
        Line()
            .stroke(Palette.hairlineStrong, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            .frame(height: 1)
            .accessibilityHidden(true)
    }

    private nonisolated struct Line: Shape {
        func path(in r: CGRect) -> Path {
            Path { $0.move(to: CGPoint(x: r.minX, y: r.midY)); $0.addLine(to: CGPoint(x: r.maxX, y: r.midY)) }
        }
    }
}

/// Where the approval stamp will land, still empty.
struct StampSpace: View {
    var body: some View {
        Text("Not bought until it's stamped here")
            .font(Typeface.body(15, .medium))
            .foregroundStyle(Palette.ink3)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .overlay(RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Palette.ink4, style: StrokeStyle(lineWidth: 2, dash: [6, 5])))
            .rotationEffect(.degrees(-3))
            .frame(maxWidth: .infinity)
    }
}

/// What this purchase would leave in the month's budget it counts against:
/// its category's own, or else the household's.
struct BudgetEffect: Equatable {
    let name: String?
    let leftMinor: Int

    init?(_ activity: Activity?, categoryId: String?, minor: Int) {
        guard let activity, minor > 0 else { return nil }
        if let categoryId, let b = activity.budgets.first(where: { $0.categoryId == categoryId }) {
            name = b.name
            leftMinor = b.budgetMinor - b.actualMinor - minor
        } else if let b = activity.budget {
            name = nil
            leftMinor = b.budgetMinor - b.actualMinor - minor
        } else {
            return nil
        }
    }

    func text(_ currency: String) -> String {
        let budget = name.map { "\($0) this month" } ?? "this month's budget"
        return leftMinor < 0
            ? "Goes \(Format.money(-leftMinor, currency)) over \(name == nil ? budget : "on \(budget)")"
            : "Leaves \(Format.money(leftMinor, currency)) \(name == nil ? "in" : "for") \(budget)"
    }
}
