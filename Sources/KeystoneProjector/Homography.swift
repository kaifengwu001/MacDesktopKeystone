import simd

/// Projective (perspective) mapping helpers for 4-point keystone correction.
///
/// The maths here is the classic square-to-quad projective map from
/// Paul Heckbert's "Projective Mappings for Image Warping" (Graphics Gems).
/// It is public-domain and battle-tested for image warping.
enum Homography {

    /// Builds a 3x3 matrix that maps the unit square corners
    /// (0,0), (1,0), (1,1), (0,1) onto the supplied quad.
    ///
    /// Column-vector convention: `dest = M * [u, v, 1]`.
    /// The quad points are expected in the order top-left, top-right,
    /// bottom-right, bottom-left, matching the unit-square traversal.
    static func squareToQuad(_ q: [SIMD2<Float>]) -> simd_float3x3 {
        precondition(q.count == 4, "squareToQuad requires exactly 4 points")

        let x0 = q[0].x, y0 = q[0].y
        let x1 = q[1].x, y1 = q[1].y
        let x2 = q[2].x, y2 = q[2].y
        let x3 = q[3].x, y3 = q[3].y

        // Heckbert uses row-vector convention with m[srcComponent][outComponent].
        var m = [[Float]](repeating: [0, 0, 0], count: 3)

        let dx1 = x1 - x2, dy1 = y1 - y2
        let dx2 = x3 - x2, dy2 = y3 - y2
        let dx3 = x0 - x1 + x2 - x3
        let dy3 = y0 - y1 + y2 - y3

        if abs(dx3) < 1e-7 && abs(dy3) < 1e-7 {
            // Affine (parallelogram) case — no perspective term.
            m[0][0] = x1 - x0; m[1][0] = x2 - x1; m[2][0] = x0
            m[0][1] = y1 - y0; m[1][1] = y2 - y1; m[2][1] = y0
            m[0][2] = 0;       m[1][2] = 0;       m[2][2] = 1
        } else {
            let det = dx1 * dy2 - dx2 * dy1
            // Guard against a fully degenerate quad.
            guard abs(det) > 1e-12 else { return matrix_identity_float3x3 }
            let a13 = (dx3 * dy2 - dx2 * dy3) / det
            let a23 = (dx1 * dy3 - dx3 * dy1) / det
            m[0][2] = a13
            m[1][2] = a23
            m[2][2] = 1
            m[0][0] = x1 - x0 + a13 * x1
            m[1][0] = x3 - x0 + a23 * x3
            m[2][0] = x0
            m[0][1] = y1 - y0 + a13 * y1
            m[1][1] = y3 - y0 + a23 * y3
            m[2][1] = y0
        }

        // Convert Heckbert's row-vector matrix into simd's column-major form
        // so that `M * columnVector` works directly in the shader.
        let col0 = SIMD3<Float>(m[0][0], m[0][1], m[0][2])
        let col1 = SIMD3<Float>(m[1][0], m[1][1], m[1][2])
        let col2 = SIMD3<Float>(m[2][0], m[2][1], m[2][2])
        return simd_float3x3(col0, col1, col2)
    }

    /// Returns the inverse mapping: projector-space uv -> source-image uv.
    /// This is what the fragment shader uses to look up the source pixel for
    /// each output pixel, giving artefact-free perspective interpolation.
    static func inverseHomography(for quad: [SIMD2<Float>]) -> simd_float3x3 {
        squareToQuad(quad).inverse
    }
}
