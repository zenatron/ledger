import MapKit
import PhotosUI
import SwiftUI

/// One purchase, front-page style, as the web's detail page: the amount as the
/// headline, the decision one tap away, the details as ruled lines, then
/// whatever this member may do with it — confirm what was paid, record a
/// refund, sleep on it, ask again, annotate, cancel, remove — and the history.
/// What is offered comes from the server (`can`), decided by the page's rules.
struct PurchaseDetailScreen: View {
    let id: String
    /// The row it was opened from, for an instant first paint; nil from a notification.
    var initial: PurchaseItem?
    let me: Me
    var onDecided: () -> Void = {}

    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerAccent) private var accent
    @State private var detail: PurchaseDetail?
    @State private var errorText: String?
    @State private var busy = false
    @State private var askDeny = false
    @State private var denyReason = ""
    @State private var decided = 0
    @State private var viewing: PurchaseDetail.Image?

    // The page's own forms.
    @State private var finalAmount = ""
    @State private var finalDate = Date.now
    @State private var refundAmount = ""
    @State private var denialAction: DenialAction?
    @State private var denialNote = ""
    @State private var holdKind: HoldKind?
    @State private var editingNote = false
    @State private var noteDraft = ""
    @State private var editingMerchant = false
    @State private var merchantDraft = ""
    @State private var editing = false
    @State private var confirming: Confirm?
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var done = 0

    private enum DenialAction { case appeal, override }
    private enum HoldKind: Identifiable { case hold, extend; var id: Self { self } }
    private enum Confirm: Identifiable {
        case cancel, delete, letGo, unseal, removePhoto
        var id: Self { self }
    }

    /// Only read once `loadedItem` is non-nil (see body).
    private var item: PurchaseItem { loadedItem! }
    private var loadedItem: PurchaseItem? { detail?.item ?? initial }
    private var can: PurchaseDetail.Can { detail?.can ?? PurchaseDetail.Can() }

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
                masthead

                if item.state == .held, let detail { heldCard(detail).padding(.top, 20) }

                decision.padding(.top, 24)

                if can.appeal || can.overrideDenial { denialCard.padding(.top, 20) }

                if let errorText {
                    Text(errorText)
                        .font(Typeface.body(15))
                        .foregroundStyle(Palette.deny)
                        .padding(.top, 12)
                }

                photos.padding(.top, 24)

                if item.sealed, let detail { sealedCard(detail).padding(.top, 20) }

                details

                if let place = detail?.place {
                    PlaceMap(place: place).padding(.top, 24)
                }

                VStack(spacing: 14) {
                    if can.complete { completeCard }
                    if can.refund { refundCard }
                    if can.cancel {
                        Button("Cancel this purchase") { confirming = .cancel }
                            .font(Typeface.body(15, .medium))
                            .foregroundStyle(Palette.ink3)
                            .padding(.top, 4)
                    }
                    if can.delete {
                        Button { confirming = .delete } label: {
                            Text("Remove this entry")
                                .font(Typeface.body(15, .semibold))
                                .foregroundStyle(Palette.deny)
                                .padding(.horizontal, 22)
                                .padding(.vertical, 11)
                                .background(Capsule().fill(Palette.deny.opacity(0.12)))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 24)

                if let history = detail?.history, !history.isEmpty {
                    Overline(text: "History").padding(.top, 28).padding(.bottom, 12)
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(Array(history.enumerated()), id: \.offset) { _, e in historyRow(e) }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 40)
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await load() }
        .fullScreenCover(item: $viewing) { img in PhotoViewer(blobId: img.blobId) }
        .sheet(isPresented: $editing) {
            if let detail {
                EditPurchaseSheet(detail: detail) { name, amount in
                    await act("edit", ["itemName": name, "amount": amount], success: true)
                }
            }
        }
        .sensoryFeedback(.success, trigger: decided)
        .sensoryFeedback(.success, trigger: done)
        .alert("Deny this request?", isPresented: $askDeny) {
            TextField("Reason (optional)", text: $denyReason)
            Button("Deny", role: .destructive) { Task { await decide(approve: false) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(item.requester.name) will see your reason and can appeal.")
        }
        .alert("Note", isPresented: $editingNote) {
            TextField("Add a note…", text: $noteDraft)
            Button("Save") { Task { await act("editNote", ["note": noteDraft]) } }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Where from?", isPresented: $editingMerchant) {
            TextField("Shop or service", text: $merchantDraft)
            Button("Save") { Task { await act("merchant", ["merchantName": merchantDraft]) } }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog(holdKind == .extend ? "Wait more" : "Sleep on it",
                            isPresented: Binding(get: { holdKind != nil }, set: { if !$0 { holdKind = nil } }),
                            titleVisibility: .visible, presenting: holdKind) { kind in
            ForEach(Self.holdStops, id: \.days) { stop in
                Button(stop.label) {
                    Task { await act(kind == .extend ? "extendHold" : "hold", ["days": String(stop.days)], success: true) }
                }
            }
        } message: { kind in
            Text(kind == .extend ? "Give it more time." : "Pause it, and decide when it wakes.")
        }
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
                            titleVisibility: .visible, presenting: confirming) { c in
            switch c {
            case .cancel: Button("Yes, cancel", role: .destructive) { Task { await act("cancel", [:], success: true) } }
            case .delete: Button("Remove", role: .destructive) { Task { await remove() } }
            case .letGo: Button("Let it go", role: .destructive) { Task { await act("letGo", [:], success: true) } }
            case .unseal: Button("Reveal now") { Task { await act("unseal", [:], success: true) } }
            case .removePhoto: Button("Remove photo", role: .destructive) { Task { await act("removeImage", [:]) } }
            }
        } message: { c in
            Text(confirmMessage(c))
        }
        .onChange(of: pickedPhoto) { _, picked in Task { await upload(picked) } }
    }

    // MARK: masthead

    private var masthead: some View {
        VStack(alignment: .leading, spacing: 0) {
            chip
            Text(Format.money(detail?.finalAmountMinor ?? item.amountMinor, item.currency))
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
            Group {
                if can.edit {
                    Button { editing = true } label: {
                        HStack(spacing: 8) {
                            itemName
                            Image(systemName: "pencil").font(.system(size: 15)).foregroundStyle(Palette.ink4)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Edit the item and amount")
                } else {
                    itemName
                }
            }
            .padding(.top, 10)
            Text(byline)
                .font(Typeface.body(15))
                .foregroundStyle(Palette.ink3)
                .padding(.top, 6)
        }
    }

    private var itemName: some View {
        Text(item.itemName)
            .font(Typeface.body(20, .medium))
            .foregroundStyle(Palette.ink2)
            .multilineTextAlignment(.leading)
    }

    /// The web's chip: the state's word, then how long it has waited and whether it's stale.
    private var chip: some View {
        let color = Self.stateColor(item.state)
        var text = Self.stateWord(item.state)
        if item.state == .pendingApproval, let since = item.requestedAt {
            if Date.now.timeIntervalSince(since) > Double(me.workspace.staleAfterHours) * 3600 { text += " · stale" }
            let days = Int(Date.now.timeIntervalSince(since) / 86_400)
            if days > 0 { text += " · \(days)d" }
        }
        return Text(text.uppercased())
            .font(Typeface.body(13, .semibold, relativeTo: .caption))
            .tracking(1.4)
            .foregroundStyle(color)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Capsule().fill(color.opacity(0.14)))
            .padding(.top, 12)
    }

    private var byline: String {
        let verb = item.state == .completed && item.requestedAt == nil ? "Logged by" : "Requested by"
        let when = item.completedAt.map { " · \(Self.longDay($0))" } ?? ""
        return "\(verb) \(item.requester.name)\(when)"
    }

    // MARK: deciding, sleeping, answering a denial

    @ViewBuilder
    private var decision: some View {
        // An older server sends no `can`: fall back to what the row says.
        let mayDecide = detail?.can.decide ?? (item.canDecide && me.canApprove)
        if item.state == .pendingApproval && mayDecide && me.canApprove {
            HStack(spacing: 10) {
                Button { Task { await decide(approve: true) } } label: {
                    Label("Approve", systemImage: "checkmark")
                }
                .buttonStyle(AccentButtonStyle())
                Button("Deny") {
                    denyReason = ""
                    askDeny = true
                }
                .buttonStyle(OutlineButtonStyle(tint: Palette.deny))
                .frame(width: 96)
                if can.hold {
                    Button { holdKind = .hold } label: {
                        Image(systemName: "moon").font(.system(size: 18, weight: .medium))
                    }
                    .buttonStyle(OutlineButtonStyle(tint: Palette.seal))
                    .frame(width: 56)
                    .accessibilityLabel("Sleep on it")
                }
            }
            .disabled(busy)
        } else if can.hold {
            Button { holdKind = .hold } label: {
                Label("Sleep on it", systemImage: "moon")
                    .font(Typeface.body(15, .semibold))
                    .foregroundStyle(Palette.seal)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.seal.opacity(0.1)))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.seal.opacity(0.26)))
            }
            .buttonStyle(.plain)
        }
    }

    private func heldCard(_ d: PurchaseDetail) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "moon.fill").font(.system(size: 18)).foregroundStyle(Palette.seal)
                VStack(alignment: .leading, spacing: 2) {
                    if let until = item.heldUntil {
                        Text(d.heldReady ? "Time to decide" : "Sleeping until \(Self.longDay(until))")
                            .font(Typeface.body(15, .semibold))
                            .foregroundStyle(Palette.seal)
                        Text(Self.heldLeft(until))
                            .font(Typeface.body(13))
                            .foregroundStyle(Palette.ink3)
                    }
                }
            }
            if can.manageHold {
                HStack(spacing: 8) {
                    if d.heldReady {
                        Button("Buy it") { Task { await act("wake", [:], success: true) } }
                            .buttonStyle(AccentButtonStyle(compact: true))
                        Button("Wait more") { holdKind = .extend }
                            .buttonStyle(OutlineButtonStyle(tint: Palette.ink2))
                    } else {
                        Button("Wake it now") { Task { await act("wake", [:], success: true) } }
                            .buttonStyle(OutlineButtonStyle(tint: Palette.ink2))
                    }
                    Button("Let it go") { confirming = .letGo }
                        .buttonStyle(OutlineButtonStyle(tint: Palette.deny))
                }
                .font(Typeface.body(14, .semibold))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Palette.seal.opacity(0.09)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.seal.opacity(0.24)))
    }

    /// After a denial both sides get a way forward, each with a note for the history.
    private var denialCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let action = denialAction {
                let appeal = action == .appeal
                Overline(text: appeal ? "What has changed" : "Why you are allowing it")
                TextField(appeal ? "It's on sale now" : "Talked it over", text: $denialNote)
                    .font(Typeface.body(16))
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surface))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.hairline))
                Text("This goes in the history, next to the denial.")
                    .font(Typeface.body(12))
                    .foregroundStyle(Palette.ink3)
                HStack(spacing: 8) {
                    Button(appeal ? "Ask again" : "Allow it") {
                        Task {
                            await act(appeal ? "appeal" : "overrideDenial", ["note": denialNote], success: true)
                            denialAction = nil
                            denialNote = ""
                        }
                    }
                    .buttonStyle(AccentButtonStyle(compact: true))
                    .disabled(denialNote.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button("Cancel") { denialAction = nil; denialNote = "" }
                        .buttonStyle(OutlineButtonStyle(tint: Palette.ink2))
                }
                .font(Typeface.body(14, .semibold))
            } else {
                Text(can.appeal ? "Something changed since this was denied? You can ask again."
                                : "You denied this. You can still allow it.")
                    .font(Typeface.body(14))
                    .foregroundStyle(Palette.ink3)
                HStack(spacing: 8) {
                    if can.appeal {
                        Button("Ask again") { denialAction = .appeal }
                            .buttonStyle(OutlineButtonStyle(tint: accent))
                    }
                    if can.overrideDenial {
                        Button("Allow it after all") { denialAction = .override }
                            .buttonStyle(OutlineButtonStyle(tint: Palette.approve))
                    }
                }
                .font(Typeface.body(14, .semibold))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.surface2))
    }

    // MARK: photo

    @ViewBuilder
    private var photos: some View {
        let images = detail?.images ?? []
        if let first = images.first, images.count == 1 {
            // One photo: shown whole, as the web shows it, with its controls on it.
            Button { viewing = first } label: {
                AuthedImage(blobId: first.blobId)
                    .aspectRatio(CGFloat(first.width) / CGFloat(max(first.height, 1)), contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: 460)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Photo. Double-tap to enlarge.")
            .overlay(alignment: .bottomTrailing) { if can.addPhoto { photoControls(replace: true).padding(12) } }
        } else if !images.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(images, id: \.blobId) { img in
                        Button { viewing = img } label: {
                            AuthedImage(blobId: img.thumbBlobId)
                                .frame(width: 160, height: 160 * CGFloat(img.height) / CGFloat(max(img.width, 1)))
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Photo. Double-tap to enlarge.")
                    }
                }
            }
            if can.addPhoto { photoControls(replace: true).padding(.top, 10) }
        } else if can.addPhoto, detail != nil {
            photoControls(replace: false)
        }
    }

    private func photoControls(replace: Bool) -> some View {
        HStack(spacing: 8) {
            PhotosPicker(selection: $pickedPhoto, matching: .images) {
                Label(replace ? "Replace" : "Add a photo", systemImage: "camera")
                    .font(Typeface.body(15, .semibold))
                    .foregroundStyle(Palette.ink)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Capsule().fill(Palette.surface))
                    .overlay(Capsule().strokeBorder(Palette.hairline))
            }
            if replace {
                Button { confirming = .removePhoto } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Palette.deny)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(Palette.surface))
                        .overlay(Circle().strokeBorder(Palette.hairline))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove photo")
            }
        }
        .disabled(busy)
    }

    private func sealedCard(_ d: PurchaseDetail) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "lock.fill")
                .font(.system(size: 14))
                .foregroundStyle(Palette.seal)
                .frame(width: 36, height: 36)
                .background(Circle().fill(Palette.seal.opacity(0.18)))
            VStack(alignment: .leading, spacing: 3) {
                Text(d.sealedFromNames.isEmpty ? "Hidden from others" : "Hidden from \(d.sealedFromNames.joined(separator: " and "))")
                    .font(Typeface.body(15, .semibold))
                    .foregroundStyle(Palette.seal)
                if let until = item.sealedUntil {
                    Text("Until \(Format.day(until)). Invisible everywhere, including totals.")
                        .font(Typeface.body(13))
                        .foregroundStyle(Palette.ink3)
                }
                if can.unseal {
                    Button("Reveal now") { confirming = .unseal }
                        .font(Typeface.body(13, .semibold))
                        .foregroundStyle(Palette.seal)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Palette.seal.opacity(0.14)))
                        .padding(.top, 6)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Palette.seal.opacity(0.07)))
    }

    // MARK: details

    private var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            Overline(text: "Details").padding(.top, 28).padding(.bottom, 6)
            Rule()
            detailRow("Requested by", item.requester.name)
            if can.annotate {
                Button {
                    merchantDraft = item.merchantName ?? ""
                    editingMerchant = true
                } label: { detailRow("From", item.merchantName ?? "Add", editable: true, placeholder: item.merchantName == nil) }
                .buttonStyle(.plain)
            } else if let merchant = item.merchantName {
                detailRow("From", merchant)
            }
            if let place = detail?.place?.label ?? item.placeLabel { detailRow("Where", place) }
            if can.annotate {
                Menu {
                    Picker("Category", selection: Binding(
                        get: { item.category?.id ?? "" },
                        set: { id in Task { await act("category", ["categoryId": id]) } })) {
                        Text("Other (no category)").tag("")
                        ForEach(me.categories) { c in
                            Text([c.icon, c.name].compactMap { $0 }.joined(separator: " ")).tag(c.id)
                        }
                    }
                } label: { detailRow("Category", categoryText, editable: true) }
                .buttonStyle(.plain)
            } else {
                detailRow("Category", categoryText)
            }
            if let at = item.completedAt { detailRow("Date", Self.longDay(at)) }
            if let detail, item.state == .pendingApproval, !detail.approvers.isEmpty {
                detailRow("Waiting on", Self.orList(detail.approvers.map { $0.memberId == me.member.id ? "you" : $0.name }))
            }
            if let detail, let final = detail.finalAmountMinor, final != detail.requestedAmountMinor {
                detailRow("Asked for", Format.money(detail.requestedAmountMinor, item.currency))
            }
            if let note = item.note, !note.isEmpty {
                Button {
                    noteDraft = note
                    editingNote = true
                } label: {
                    HStack(alignment: .firstTextBaseline) {
                        Text(note).font(Typeface.body(17)).foregroundStyle(Palette.ink2)
                            .multilineTextAlignment(.leading)
                        Spacer()
                        if can.annotate { Image(systemName: "pencil").font(.system(size: 13)).foregroundStyle(Palette.ink4) }
                    }
                    .padding(.vertical, 14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!can.annotate)
                Rule()
            } else if can.annotate {
                Button {
                    noteDraft = ""
                    editingNote = true
                } label: {
                    Label("Add a note", systemImage: "pencil")
                        .font(Typeface.body(17))
                        .foregroundStyle(Palette.ink3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Rule()
            }
        }
    }

    private var categoryText: String {
        item.category.map { [$0.icon, $0.name].compactMap { $0 }.joined(separator: " ") } ?? "Uncategorized"
    }

    private func detailRow(_ label: String, _ value: String, editable: Bool = false, placeholder: Bool = false) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(label).foregroundStyle(Palette.ink3)
                Spacer(minLength: 16)
                Text(value)
                    .foregroundStyle(placeholder ? Palette.ink4 : Palette.ink)
                    .multilineTextAlignment(.trailing)
                if editable {
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Palette.ink4)
                }
            }
            .font(Typeface.body(17))
            .padding(.vertical, 14)
            .contentShape(Rectangle())
            Rule()
        }
    }

    // MARK: confirm, refund

    private var completeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Mark as bought").font(Typeface.body(16, .semibold)).foregroundStyle(Palette.ink)
                Text(completeHint)
                    .font(Typeface.body(13))
                    .foregroundStyle(Palette.ink3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Overline(text: "Actually spent")
                    TextField("Final amount", text: $finalAmount)
                        .keyboardType(.decimalPad)
                        .font(Typeface.body(17))
                        .monospacedDigit()
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.paper))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.hairline))
                        .accessibilityLabel("Final amount")
                }
                VStack(alignment: .leading, spacing: 6) {
                    Overline(text: "On")
                    DatePicker("Date", selection: $finalDate, in: ...Date.now, displayedComponents: .date)
                        .labelsHidden()
                        .frame(height: 46)
                }
            }
            Button { Task { await complete() } } label: { Text("Complete purchase") }
                .buttonStyle(AccentButtonStyle())
                .disabled(busy || !MoneyField.isPositive(finalAmount))
        }
        .padding(18)
        .background(cardBackground)
        .onAppear {
            if finalAmount.isEmpty, let d = detail {
                finalAmount = MoneyField.decimal(d.approvedAmountMinor ?? d.requestedAmountMinor, item.currency)
            }
        }
    }

    private var completeHint: String {
        var s = "Enter what you actually spent. A large overage triggers re-approval."
        if let b = detail?.bucket {
            s += " It comes out of \(b.name), which holds \(Format.money(b.balanceMinor, item.currency))."
        }
        return s
    }

    private var refundCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Record a refund").font(Typeface.body(16, .semibold)).foregroundStyle(Palette.ink)
            HStack(spacing: 10) {
                TextField("Amount", text: $refundAmount)
                    .keyboardType(.decimalPad)
                    .font(Typeface.body(17))
                    .monospacedDigit()
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.paper))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.hairline))
                    .accessibilityLabel("Refund amount")
                Button("Record") {
                    Task {
                        await act("refund", ["refundAmount": refundAmount], success: true)
                        refundAmount = ""
                    }
                }
                .buttonStyle(OutlineButtonStyle(tint: Palette.ink))
                .frame(width: 110)
                .disabled(busy || !MoneyField.isPositive(refundAmount))
            }
        }
        .padding(18)
        .background(cardBackground)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(Palette.surface)
            .shadow(color: Palette.ink.opacity(0.05), radius: 10, y: 4)
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Palette.hairline))
    }

    // MARK: history

    private func historyRow(_ e: PurchaseDetail.Event) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Circle()
                .fill(Self.stateColor(e.toState))
                .frame(width: 8, height: 8)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            Text([Self.stateWord(e.toState), e.actorName, e.reason].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                .font(Typeface.body(15))
                .foregroundStyle(Palette.ink2)
            Spacer(minLength: 8)
            Text(Format.day(e.at) + (e.amountMinor.map { " · \(Format.money($0, item.currency))" } ?? ""))
                .font(Typeface.body(13))
                .monospacedDigit()
                .foregroundStyle(Palette.ink3)
        }
    }

    // MARK: words

    static func stateWord(_ state: PurchaseState) -> String {
        switch state {
        case .draft: "Draft"
        case .pendingApproval: "Waiting"
        case .approved: "Approved"
        case .denied: "Denied"
        case .cancelled: "Cancelled"
        case .completed: "Completed"
        case .refunded: "Refunded"
        case .held: "Sleeping"
        }
    }

    static func stateColor(_ state: PurchaseState) -> Color {
        switch state {
        case .pendingApproval: Palette.pending
        case .approved, .completed: Palette.approve
        case .denied: Palette.deny
        case .held: Palette.seal
        case .refunded: Palette.info
        default: Palette.ink3
        }
    }

    /// "Tuesday, December 1".
    static func longDay(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.wide).month(.wide).day())
    }

    /// "3 days left" · "tomorrow" · "ready".
    static func heldLeft(_ until: Date) -> String {
        let s = until.timeIntervalSinceNow
        if s <= 0 { return "ready" }
        let days = Int((s / 86_400).rounded(.up))
        return days <= 1 ? "tomorrow" : "\(days) days left"
    }

    /// The web's "sleep on it" stops; 0.5 is "1 night", waking at 9 the next morning.
    static let holdStops: [(label: String, days: Double)] = [
        ("1 night", 0.5), ("2 days", 2), ("3 days", 3), ("5 days", 5), ("1 week", 7), ("10 days", 10), ("2 weeks", 14)
    ]

    private var confirmTitle: String {
        switch confirming {
        case .cancel: "Cancel this purchase?"
        case .delete: "Remove this entry?"
        case .letGo: "Let it go?"
        case .unseal: "Reveal this purchase now?"
        case .removePhoto: "Remove the photo?"
        case nil: ""
        }
    }

    private func confirmMessage(_ c: Confirm) -> String {
        switch c {
        case .cancel: "It won't be requested or recorded."
        case .delete: detail?.parentId != nil
            ? "The refund is deleted for everyone and the original goes back to paid. This can't be undone."
            : "It's deleted for everyone, and any refunds against it go too. This can't be undone."
        case .letGo: "This cancels the request."
        case .unseal: "It becomes visible to everyone immediately."
        case .removePhoto: "The photo is removed from this purchase."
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

    /// One of the detail page's own actions, then a fresh read.
    private func act(_ action: String, _ fields: [String: String], success: Bool = false) async {
        guard let api = session.api else { return }
        busy = true
        defer { busy = false }
        do {
            try await api.act("purchases/\(id)", action, fields)
            if success { done += 1 } else { Haptics.tap() }
            errorText = nil
            onDecided()
            await load()
        } catch {
            Haptics.error()
            session.handle(error)
            errorText = error.localizedDescription
        }
    }

    private func complete() async {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = me.workspace.timeZone
        f.dateFormat = "yyyy-MM-dd"
        await act("complete", ["finalAmount": finalAmount, "finalDate": f.string(from: finalDate)], success: true)
    }

    private func remove() async {
        guard let api = session.api else { return }
        busy = true
        defer { busy = false }
        do {
            try await api.act("purchases/\(id)", "delete", [:])
            Haptics.warning()
            onDecided()
            dismiss()
        } catch {
            Haptics.error()
            session.handle(error)
            errorText = error.localizedDescription
        }
    }

    private func upload(_ picked: PhotosPickerItem?) async {
        guard let picked, let api = session.api,
              let data = try? await picked.loadTransferable(type: Data.self),
              let image = UIImage(data: data), let jpeg = NewPurchaseSheet.jpeg(image) else { return }
        pickedPhoto = nil
        busy = true
        defer { busy = false }
        do {
            try await api.put("purchases/\(id)/photo", data: jpeg, contentType: "image/jpeg")
            done += 1
            await load()
        } catch {
            Haptics.error()
            session.handle(error)
            errorText = error.localizedDescription
        }
    }
}

/// The item and amount: substance, editable before it's bought (the web's masthead edit).
struct EditPurchaseSheet: View {
    let detail: PurchaseDetail
    let save: (String, String) async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var amount = ""
    @State private var busy = false
    @FocusState private var amountFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    MoneyField(amount: $amount, currency: detail.item.currency, focus: $amountFocused).padding(.top, 8)
                    LineField(placeholder: "What is it?", text: $name, large: true).padding(.top, 8)
                    if detail.item.state == .approved {
                        SummaryNote(text: detail.approvers.isEmpty
                            ? "This didn't need approval, so changes apply right away."
                            : "Changing the item or amount sends this back to \(PurchaseDetailScreen.orList(detail.approvers.map(\.name))) for approval.")
                            .padding(.top, 16)
                    }
                    SubmitButton(title: "Save changes", busy: busy, enabled: canSave) {
                        Task {
                            busy = true
                            await save(name.trimmingCharacters(in: .whitespaces), amount)
                            busy = false
                            dismiss()
                        }
                    }
                    .padding(.top, 24)
                }
                .padding(.horizontal, 20)
            }
            .paperBackground()
            .navigationTitle("Edit purchase")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
            }
            .onAppear {
                name = detail.item.itemName
                amount = MoneyField.decimal(detail.requestedAmountMinor, detail.item.currency)
            }
        }
    }

    private var canSave: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty && MoneyField.isPositive(amount) }
}

/// The accent-filled pill: the web's `btn-accent`, for a page's main action.
struct AccentButtonStyle: ButtonStyle {
    var compact = false
    @Environment(\.ledgerAccent) private var accent
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typeface.body(compact ? 14 : 17, .semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: compact ? nil : .infinity)
            .padding(.horizontal, compact ? 16 : 20)
            .padding(.vertical, compact ? 10 : 15)
            .background(Capsule().fill(accent))
            .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.8 : 1)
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
