import MapKit
import PhotosUI
import SwiftUI

/// One purchase, front-page style: the amount as the headline, the details as
/// ruled lines, the history beneath. While it's a request it reads as one:
/// who is asking, for what, in their words, and what a yes would leave. The one next step it's waiting on sits in
/// a bar at the bottom; the rarer moves (refund, sleep on it, cancel, delete)
/// are behind the toolbar's ellipsis; anything needing a figure or a word
/// opens a half sheet. What is offered comes from the server (`can`).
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
    /// Where the page's last line ends on screen, so the stamp can land below it.
    @State private var contentEnd: CGFloat = 0
    @State private var viewing: PurchaseDetail.Image?

    // Inline edits and confirmations.
    @State private var editingNote = false
    @State private var noteDraft = ""
    @State private var editingMerchant = false
    @State private var merchantDraft = ""
    @State private var editing = false
    @State private var form: PurchaseForm.Kind?
    @State private var confirming: Confirm?
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var done = 0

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
                if isRequest { request } else { masthead }

                if item.state == .held { heldNote.padding(.top, 20) }

                if let errorText {
                    Text(errorText)
                        .font(Typeface.body(15))
                        .foregroundStyle(Palette.deny)
                        .padding(.top, 12)
                }

                if !isRequest || !hasPhoto { photos.padding(.top, 24) }

                if item.sealed, let detail { sealedNote(detail).padding(.top, 20) }

                details

                if let place = detail?.place {
                    PlaceMap(place: place).padding(.top, 24)
                }

                if let history = detail?.history, !history.isEmpty {
                    Overline(text: "History").padding(.top, 28).padding(.bottom, 12)
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(Array(history.enumerated()), id: \.offset) { _, e in historyRow(e) }
                    }
                }
            }
            .padding(.horizontal, 20)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { contentEnd = $0 }
            .padding(.bottom, 40)
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await load() }
        // The one next step this purchase is waiting on, within reach of a thumb.
        .safeAreaBar(edge: .bottom, spacing: 0) { actionBar }
        .scrollEdgeEffectStyle(.soft, for: .bottom)
        // One bar at the bottom, not two: while it waits on you, the tabs step aside.
        .toolbar(hasNextStep ? .hidden : .automatic, for: .tabBar)
        .animation(.snappy(duration: 0.25), value: hasNextStep)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { moreMenu } }
        .sheet(item: $form) { kind in
            if let detail {
                PurchaseForm(kind: kind, detail: detail, me: me) { fields in
                    try await perform(kind.action, fields)
                }
            }
        }
        .fullScreenCover(item: $viewing) { img in PhotoViewer(blobId: img.blobId) }
        .sheet(isPresented: $editing) {
            if let detail {
                EditPurchaseSheet(detail: detail) { name, amount in
                    await act("edit", ["itemName": name, "amount": amount], success: true)
                }
            }
        }
        .overlay { ApprovalStamp(trigger: decided, contentEnd: contentEnd) }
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

    // MARK: the request

    private var isRequest: Bool { item.state == .pendingApproval }
    private var hasPhoto: Bool { detail?.images.isEmpty == false }
    private var isMine: Bool { item.requester.memberId == me.member.id }

    private var request: some View {
        VStack(spacing: 0) {
            asker.padding(.top, 8)
            if hasPhoto {
                photos.padding(.top, 20)
            } else {
                ServiceMark(label: ServiceMark.known(item.merchantName, item.itemName), emoji: item.category?.icon, symbol: "bag",
                            tint: item.category?.color.map { Palette.tint($0) }, size: 84)
                    .padding(.top, 28)
            }
            editableName {
                Text(item.itemName)
                    .font(Typeface.display(28, relativeTo: .title))
                    .foregroundStyle(Palette.ink)
                    .multilineTextAlignment(.center)
            }
            .padding(.top, 18)
            SplitFigure(minor: item.amountMinor, currency: item.currency)
            if let note = item.note, !note.isEmpty { quote(note).padding(.top, 14) }
            if let detail, let effect = RequestEffect(detail) {
                RequestEffectView(effect: effect, currency: item.currency).padding(.top, 24)
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// "Bob asks for", and how long they've been waiting: amber once it's stale.
    private var asker: some View {
        let since = item.requestedAt ?? item.createdAt
        let stale = Date.now.timeIntervalSince(since) > Double(me.workspace.staleAfterHours) * 3600
        return VStack(spacing: 8) {
            Text(String(item.requester.name.prefix(1)).uppercased())
                .font(Typeface.display(18, relativeTo: .headline))
                .foregroundStyle(Palette.paper)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge) // the circle doesn't grow
                .frame(width: 40, height: 40)
                .background(Circle().fill(Palette.ink))
                .accessibilityHidden(true)
            Text(isMine ? "You're asking for" : "\(item.requester.name) is asking for")
                .font(Typeface.body(17, .medium))
                .foregroundStyle(Palette.ink)
            Text(Self.waited(since))
                .font(Typeface.body(14, stale ? .semibold : .regular))
                .foregroundStyle(stale ? Palette.pending : Palette.ink3)
        }
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .combine)
    }

    /// "Asked today" · "Waiting since yesterday" · "Waiting 32 days".
    private static func waited(_ since: Date) -> String {
        let cal = Calendar.current
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: since), to: cal.startOfDay(for: .now)).day ?? 0
        return days <= 0 ? "Asked today" : days == 1 ? "Waiting since yesterday" : "Waiting \(days) days"
    }

    /// Their reason, in their words. Tapping edits it when it's yours to edit.
    @ViewBuilder
    private func quote(_ note: String) -> some View {
        let words = Text("“\(note)”")
            .font(Typeface.body(18))
            .foregroundStyle(Palette.ink2)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12)
        if can.annotate {
            Button {
                noteDraft = note
                editingNote = true
            } label: { words }
            .buttonStyle(.plain)
            .accessibilityHint("Edit the note")
        } else {
            words
        }
    }

    @ViewBuilder
    private func editableName<L: View>(@ViewBuilder _ label: () -> L) -> some View {
        if can.edit {
            Button { editing = true } label: {
                HStack(spacing: 8) {
                    label()
                    Image(systemName: "pencil").font(.system(size: 15)).foregroundStyle(Palette.ink4)
                }
            }
            .buttonStyle(.plain)
            .accessibilityHint("Edit the item and amount")
        } else {
            label()
        }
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
            editableName { itemName }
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

    /// The web's chip: the state's word. A waiting request has its own heading instead.
    private var chip: some View {
        let color = Self.stateColor(item.state)
        return Text(Self.stateWord(item.state).uppercased())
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

    // MARK: the next step, and everything else

    private var hasNextStep: Bool {
        let mayDecide = (detail?.can.decide ?? item.canDecide) && me.canApprove && item.state == .pendingApproval
        return mayDecide || can.complete || can.manageHold || can.appeal || can.overrideDenial
    }

    /// What this purchase is waiting on, if it's waiting on this member: the
    /// state machine has at most one or two next steps, so they get the bar.
    @ViewBuilder
    private var actionBar: some View {
        let mayDecide = (detail?.can.decide ?? item.canDecide) && me.canApprove && item.state == .pendingApproval
        let ready = detail?.heldReady ?? false
        if hasNextStep {
            HStack(spacing: 10) {
                if mayDecide {
                    Button(role: .destructive) { denyReason = ""; askDeny = true } label: {
                        Text("Deny").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                    .tint(Palette.deny)
                    Button { Task { await decide(approve: true) } } label: {
                        // Paper, not white: the green is light in dark mode, and white on it is too faint to read.
                        Label("Approve", systemImage: "checkmark").frame(maxWidth: .infinity)
                            .foregroundStyle(Palette.paper)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Palette.approve)
                } else if can.complete {
                    Button { form = .complete } label: {
                        Label("Mark as Bought", systemImage: "bag.badge.checkmark").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                } else if can.manageHold {
                    holdMenu(extend: true) { Text(ready ? "Wait More" : "Sleep Longer").frame(maxWidth: .infinity) }
                        .buttonStyle(.glass)
                    Button { Task { await act("wake", [:], success: true) } } label: {
                        Text(ready ? "Buy It" : "Wake Now").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Palette.seal)
                } else {
                    if can.appeal {
                        Button { form = .appeal } label: { Text("Ask Again").frame(maxWidth: .infinity) }
                            .buttonStyle(.glassProminent)
                    }
                    if can.overrideDenial {
                        Button { form = .override } label: { Text("Allow It").frame(maxWidth: .infinity) }
                            .buttonStyle(.glassProminent)
                            .tint(Palette.approve)
                    }
                }
            }
            .font(Typeface.body(17, .semibold))
            // One line always. Like the system's own bars, it stops growing before the page does.
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .controlSize(.large)
            .disabled(busy)
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 4)
        }
    }

    /// The rarer moves, where iOS keeps them: behind the toolbar's ellipsis.
    private var moreMenu: some View {
        Menu {
            if can.edit {
                Button { editing = true } label: { Label("Edit Item and Amount", systemImage: "pencil") }
            }
            if can.hold {
                holdMenu(extend: false) { Label("Sleep On It", systemImage: "moon") }
            }
            if can.manageHold {
                Button(role: .destructive) { confirming = .letGo } label: { Label("Let It Go", systemImage: "xmark.circle") }
            }
            if can.refund {
                Button { form = .refund } label: { Label("Record a Refund", systemImage: "arrow.uturn.backward") }
            }
            if can.unseal {
                Button { confirming = .unseal } label: { Label("Reveal Now", systemImage: "lock.open") }
            }
            Section {
                Button {
                    UIPasteboard.general.string = Format.money(item.amountMinor, item.currency)
                    Haptics.tap()
                } label: { Label("Copy Amount", systemImage: "doc.on.doc") }
                ShareLink(item: "\(item.itemName) · \(Format.money(item.amountMinor, item.currency))") {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            }
            if can.cancel || can.delete {
                Section {
                    if can.cancel {
                        Button(role: .destructive) { confirming = .cancel } label: {
                            Label("Cancel Purchase", systemImage: "xmark")
                        }
                    }
                    if can.delete {
                        Button(role: .destructive) { confirming = .delete } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel("More")
    }

    /// The web's "sleep on it" stops, as a native submenu.
    private func holdMenu<L: View>(extend: Bool, @ViewBuilder label: () -> L) -> some View {
        Menu(content: {
            ForEach(Self.holdStops, id: \.days) { stop in
                Button(stop.label) {
                    Task { await act(extend ? "extendHold" : "hold", ["days": String(stop.days)], success: true) }
                }
            }
        }, label: label)
    }

    /// Asleep: when it wakes. Waking and letting go are in the bar and the menu.
    private var heldNote: some View {
        HStack(spacing: 12) {
            Image(systemName: "moon.fill").font(.system(size: 18)).foregroundStyle(Palette.seal)
            VStack(alignment: .leading, spacing: 2) {
                if let until = item.heldUntil {
                    Text(detail?.heldReady == true ? "Time to decide" : "Sleeping until \(Self.longDay(until))")
                        .font(Typeface.body(15, .semibold))
                        .foregroundStyle(Palette.seal)
                    Text(Self.heldLeft(until))
                        .font(Typeface.body(13))
                        .foregroundStyle(Palette.ink3)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Palette.seal.opacity(0.09)))
    }

    // MARK: photo

    @ViewBuilder
    private var photos: some View {
        let images = detail?.images ?? []
        if let first = images.first, images.count == 1 {
            // One photo: shown whole, as the web shows it, with its controls on it.
            Button { viewing = first } label: {
                Group {
                    if isRequest {
                        // Cropped, so what a yes would leave stays above the buttons. A tap shows it whole.
                        Color.clear.frame(height: 190).overlay { AuthedImage(blobId: first.blobId) }
                    } else {
                        AuthedImage(blobId: first.blobId)
                            .aspectRatio(CGFloat(first.width) / CGFloat(max(first.height, 1)), contentMode: .fit)
                            .frame(maxWidth: .infinity, maxHeight: 460)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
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

    private func sealedNote(_ d: PurchaseDetail) -> some View {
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
            } else if !isRequest || item.category != nil {
                detailRow("Category", categoryText)
            }
            if let at = item.completedAt { detailRow("Date", Self.longDay(at)) }
            if let detail, item.state == .pendingApproval, !detail.approvers.isEmpty {
                detailRow("Waiting on", Self.orList(detail.approvers.map { $0.memberId == me.member.id ? "you" : $0.name }))
            }
            if let detail, let final = detail.finalAmountMinor, final != detail.requestedAmountMinor {
                detailRow("Asked for", Format.money(detail.requestedAmountMinor, item.currency))
            }
            if let note = item.note, !note.isEmpty, !isRequest {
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
            } else if can.annotate, item.note?.isEmpty != false {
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

    /// One of the detail page's actions from a sheet: errors stay in the sheet.
    private func perform(_ action: String, _ fields: [String: String]) async throws {
        guard let api = session.api else { return }
        try await api.act("purchases/\(id)", action, fields)
        done += 1
        errorText = nil
        onDecided()
        await load()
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
