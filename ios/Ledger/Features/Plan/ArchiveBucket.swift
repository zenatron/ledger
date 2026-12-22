import SwiftUI

extension View {
    /// Archiving a bucket asks where its money goes, as an action sheet: one
    /// button for each of your other buckets to move it into, or keep it where
    /// it is (archived, still counted as set aside, out of sight). A bucket
    /// that holds nothing just asks to confirm.
    func archiveBucketDialog(_ bucket: Binding<Bucket?>, plan: BucketsPlan,
                             perform: @escaping (Bucket, _ transferTo: Bucket?) async -> Void) -> some View {
        let b = bucket.wrappedValue
        let holds = (b?.balanceMinor ?? 0) > 0
        let targets = b.map { from in
            plan.buckets.filter { $0.mine && $0.id != from.id && $0.status != "archived" && $0.currency == from.currency }
        } ?? []
        return confirmationDialog(
            "Archive \(b?.name ?? "this bucket")?",
            isPresented: Binding(get: { bucket.wrappedValue != nil }, set: { if !$0 { bucket.wrappedValue = nil } }),
            titleVisibility: .visible, presenting: b
        ) { from in
            if holds {
                ForEach(targets) { to in
                    Button("Move \(Format.money(from.balanceMinor, from.currency)) to \(to.name)") {
                        Task { await perform(from, to) }
                    }
                }
                Button("Archive and Keep It Here", role: .destructive) { Task { await perform(from, nil) } }
            } else {
                Button("Archive", role: .destructive) { Task { await perform(from, nil) } }
            }
        } message: { from in
            Text(holds
                ? "It still holds \(Format.money(from.balanceMinor, from.currency)). Kept here, that money stays set aside, out of sight."
                : "It stops accruing. Its history stays.")
        }
    }
}
