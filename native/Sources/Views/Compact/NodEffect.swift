import SwiftUI

// D2 Кивок (SPEC §4.3): once, never looping — the ears' bottom edge dips +6 pt in 120 ms (easeOut), then springs
// back with spring(0.30, 0.55); at the same time the rim glints amber (coral for a failure), 0 → 60 % → 0 over
// 600 ms. Reduce Motion: the glint only. The presenter (WP-3) runs the sequence and its limits and publishes
// `Presenter.nod` (dip, glint, tint); StageLayout folds the dip into the ears' ShapeSpec. This file only turns that
// state into pixels.

enum NodEffect {
    /// The glint: a 1 pt rim on the ears' sides and bottom in the nod's tint at the glint's opacity.
    struct Glint: View {
        let spec: ShapeSpec
        let nod: NodState

        var body: some View {
            if nod.glint > 0.001 {
                SilhouetteRim(spec: spec, color: nod.tint.color.opacity(nod.glint), width: 1)
            }
        }
    }
}
