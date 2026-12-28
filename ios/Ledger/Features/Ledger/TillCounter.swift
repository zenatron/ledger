import SwiftUI

/// The figure on a counter's number drums, behind little shutters until it's
/// asked for. Hidden, it always shows the same six shutters, so the width of
/// the window says nothing about the size of the sum.
struct TillCounter: View {
    /// The formatted figure, or nil while hidden or still loading.
    let figure: String?
    /// Shown on the currency plate while there's no figure.
    let symbol: String
    var negative = false

    @Environment(\.accessibilityReduceMotion) private var still
    @ScaledMetric(relativeTo: .largeTitle) private var scaled: CGFloat = 56
    /// What the drums last showed, so they're still there as the shutters come down.
    @State private var last: Parts?
    /// The shutters are all the way down. The drums are blank then, so nothing that
    /// sees behind a shutter (a press, a preview, a screenshot) finds a figure there.
    @State private var shut = true

    private static let slots = 6

    private struct Parts: Equatable {
        var lead = "", trail = ""
        var digits: [Int] = []
        /// The separator printed after a digit, keyed by its place from the left.
        var marks: [Int: String] = [:]

        init(_ s: String) {
            let chars = Array(s)
            guard let a = chars.firstIndex(where: \.isWholeNumber), let b = chars.lastIndex(where: \.isWholeNumber) else {
                lead = s
                return
            }
            lead = String(chars[..<a]).trimmingCharacters(in: .whitespaces)
            trail = String(chars[(b + 1)...]).trimmingCharacters(in: .whitespaces)
            for c in chars[a...b] {
                if let d = c.wholeNumberValue { digits.append(d) } else { marks[digits.count - 1] = c.isWhitespace ? " " : String(c) }
            }
        }
    }

    var body: some View {
        let height = min(scaled, 84)
        let parts = figure.map(Parts.init) ?? last
        let hidden = figure == nil
        let blank = hidden && shut
        let count = max(Self.slots, blank ? 0 : parts?.digits.count ?? 0)
        let pad = count - (parts?.digits.count ?? 0)
        let marks = blank ? [:] : parts?.marks ?? [:]
        GeometryReader { geo in
            let lead = blank ? symbol : parts?.lead ?? symbol
            let trail = blank ? "" : parts?.trail ?? ""
            let plate = { (s: String) in s.isEmpty ? 0 : max(height * 0.44, CGFloat(s.count) * height * 0.3) }
            let gap: CGFloat = 2
            let fixed = plate(lead) + plate(trail) + CGFloat(marks.count) * (height * 0.17) + gap * CGFloat(count + 1)
            let width = min(height * 0.82, max(8, (geo.size.width - fixed) / CGFloat(count)))
            HStack(spacing: gap) {
                if !lead.isEmpty { self.plate(lead, width: plate(lead), height: height) }
                // Keyed from the right: the cents drum stays the cents drum as the sum grows.
                ForEach(-count..<0, id: \.self) { key in
                    let slot = count + key
                    let i = slot - pad
                    let digit: Int? = blank ? nil : i >= 0 && i < (parts?.digits.count ?? 0) ? parts?.digits[i] : nil
                    Drum(digit: digit, turn: hidden && !still ? 3 + slot % 4 : 0, width: width, height: height, negative: negative && !hidden)
                        // Only showing turns them. Hiding leaves the figure standing until the shutter is down,
                        // so no other number is ever seen on the way.
                        .animation(still ? nil : hidden ? .linear(duration: 0.01).delay(0.3)
                            : .timingCurve(0.2, 0.75, 0.25, 1, duration: 0.42 + 0.05 * Double(slot)), value: hidden)
                        .geometryGroup() // the turn's timing is the digits' alone; the drum moves with the till
                        .overlay { Shutter(open: !hidden, height: height) }
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    if let mark = marks[i] {
                        Text(mark)
                            .font(.custom(Typeface.displayBold, fixedSize: height * 0.46))
                            .foregroundStyle(Color(red: 0.93, green: 0.87, blue: 0.74))
                            .frame(width: height * 0.17 - gap, height: height, alignment: .bottom)
                            .padding(.bottom, 1)
                    }
                }
                if !trail.isEmpty { self.plate(trail, width: plate(trail), height: height) }
            }
            .frame(width: geo.size.width, height: height)
        }
        .frame(height: height)
        .padding(5)
        .background(Color(red: 0.09, green: 0.06, blue: 0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        // Sunk into its frame: shade under the top edge.
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(LinearGradient(colors: [.black.opacity(0.7), .clear], startPoint: .top, endPoint: .center), lineWidth: 3))
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Brass.gradient))
        .shadow(color: .black.opacity(0.35), radius: 3, y: 2)
        .accessibilityHidden(true)
        .onChange(of: figure, initial: true) { _, new in if let new { last = Parts(new) } }
        .task(id: figure == nil) {
            if figure == nil {
                if !shut { try? await Task.sleep(for: .milliseconds(320)) }
                if !Task.isCancelled { withAnimation(.easeOut(duration: 0.15)) { shut = true; last = nil } }
            } else {
                shut = false
            }
        }
    }

    /// The currency and any minus sign, stamped on a fixed brass plate.
    private func plate(_ s: String, width: CGFloat, height: CGFloat) -> some View {
        Text(s)
            .font(.custom(Typeface.displayBold, fixedSize: height * 0.46))
            .minimumScaleFactor(0.5)
            .lineLimit(1)
            .foregroundStyle(negative && figure != nil ? Color(red: 0.55, green: 0.04, blue: 0.04) : Color(red: 0.23, green: 0.15, blue: 0.04))
            .frame(width: width, height: height)
            .background(Brass.gradient, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

/// The metal the till is trimmed with.
enum Brass {
    static let gradient = LinearGradient(
        stops: [.init(color: Color(red: 0.98, green: 0.89, blue: 0.63), location: 0),
                .init(color: Color(red: 0.80, green: 0.62, blue: 0.28), location: 0.45),
                .init(color: Color(red: 0.90, green: 0.75, blue: 0.42), location: 0.7),
                .init(color: Color(red: 0.55, green: 0.40, blue: 0.16), location: 1)],
        startPoint: .top, endPoint: .bottom)
}

/// One wheel of the counter: ivory by day, black with cream figures by night.
/// `turn` is how many places short of its figure it stands.
private struct Drum: View, Animatable {
    let digit: Int?
    var turn: Double
    let width: CGFloat
    let height: CGFloat
    let negative: Bool

    init(digit: Int?, turn: Int, width: CGFloat, height: CGFloat, negative: Bool) {
        self.digit = digit
        self.turn = Double(turn)
        self.width = width
        self.height = height
        self.negative = negative
    }

    var animatableData: Double {
        get { turn }
        set { turn = newValue }
    }

    private static let face = Palette.dynamic(0xFBF6E9, 0x2B251D)
    private static let ink = Palette.dynamic(0x1F1710, 0xF6EFDF)
    private static let red = Palette.dynamic(0xB3161B, 0xFF7A70)

    var body: some View {
        ZStack {
            Self.face
            if let digit {
                let at = Double(digit) - turn
                let below = at.rounded(.down)
                figure(Int(below), shift: below - at)
                if at != below { figure(Int(below) + 1, shift: below + 1 - at) }
            }
            // The curve of the wheel.
            LinearGradient(
                stops: [.init(color: .black.opacity(0.42), location: 0), .init(color: .black.opacity(0.06), location: 0.22),
                        .init(color: .white.opacity(0.10), location: 0.42), .init(color: .clear, location: 0.6),
                        .init(color: .black.opacity(0.08), location: 0.8), .init(color: .black.opacity(0.48), location: 1)],
                startPoint: .top, endPoint: .bottom)
        }
        .frame(width: width, height: height)
    }

    private func figure(_ n: Int, shift: Double) -> some View {
        Text("\(((n % 10) + 10) % 10)")
            .font(.custom(Typeface.displayBold, fixedSize: min(height * 0.7, width * 1.45)))
            .foregroundStyle(negative ? Self.red : Self.ink)
            .scaleEffect(y: max(0.3, 1 - abs(shift) * 0.6))
            .offset(y: shift * height * 0.72)
    }
}

/// A slatted brass shutter that rolls up out of the window.
private struct Shutter: View {
    let open: Bool
    let height: CGFloat
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<5, id: \.self) { i in
                LinearGradient(colors: [Color(red: 0.93, green: 0.80, blue: 0.49), Color(red: 0.62, green: 0.46, blue: 0.19)],
                               startPoint: .top, endPoint: .bottom)
                    .overlay(alignment: .bottom) { Color.black.opacity(0.35).frame(height: 1) }
                    .overlay(alignment: .bottom) {
                        // The pull, on the last slat.
                        if i == 4 { Capsule().fill(Color.black.opacity(0.45)).frame(width: height * 0.22, height: 3).padding(.bottom, 3) }
                    }
            }
        }
        .frame(height: height)
        .offset(y: open && !still ? -height : 0)
        .opacity(open && still ? 0 : 1)
        .animation(.easeInOut(duration: still ? 0.2 : 0.28), value: open)
    }
}

/// The walnut the till is made of, rendered in the objects' studio.
struct Walnut: View {
    var body: some View {
        Image("till-walnut")
            .resizable()
            .scaledToFill()
            .overlay(Palette.dynamic(0x1E0E04, 0x0A0502, lightAlpha: 0.22, darkAlpha: 0.45))
            .accessibilityHidden(true)
    }
}
