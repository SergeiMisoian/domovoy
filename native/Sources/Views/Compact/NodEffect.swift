import SwiftUI

// D2. The spring thickens the inner rim without moving the shell into the workspace.
// With Reduce Motion the spring stays at zero and the colour still fades in and out.
enum NodEffect {
    struct Glint: View {
        let spec: ShapeSpec
        let nod: NodState

        var body: some View {
            if nod.glint > 0.001 {
                let intensity = min(1, max(0, nod.dip / Tokens.Geometry.nodDip))
                SilhouetteRim(spec: spec, color: nod.tint.color.opacity(nod.glint), width: 1 + intensity)
            }
        }
    }
}
