"""Builds the AirPods meshes for the connection island.

Each bud is modelled as signed distance fields: the head and stem are melted into one seamless
body with a smooth union, and the ear tip, vents and microphone ring are separate parts that sit on
its surface, each with its own material. Marching cubes turns them into meshes, with normals taken
from the field's gradient so the shading is smooth. Output: Resources/AirPods/<model>.mesh, one
left bud (ear tip pointing +x); the app mirrors it for the right one.

File format, little-endian: "APM1", part count (u32); then for each part: name (16 bytes, NUL
padded), material (u32: 0 plastic, 1 silicone, 2 black, 3 metal, 4 mesh), vertex count, triangle count
(u32 each), positions (f32 x3), normals (f32 x3), indices (u32 x3).

Run: python3 scripts/airpods/generate.py
"""
import struct, sys, os
import numpy as np
from skimage import measure

OUT = os.path.join(os.path.dirname(__file__), "..", "..", "Resources", "AirPods")

def smin(a, b, k):
    h = np.clip(0.5 + 0.5 * (b - a) / k, 0, 1)
    return b * (1 - h) + a * h - k * h * (1 - h)

def ellipsoid(p, c, r):
    q = (p - c) / r
    k0 = np.linalg.norm(q, axis=-1)
    k1 = np.linalg.norm(q / r, axis=-1)
    return k0 * (k0 - 1) / np.maximum(k1, 1e-9)

def capsule(p, a, b, r, zscale=1.0):
    p = p.copy(); p[..., 2] /= zscale
    a = np.array(a, float); b = np.array(b, float)
    pa = p - a; ba = b - a
    h = np.clip((pa @ ba) / (ba @ ba), 0, 1)
    return np.linalg.norm(pa - h[..., None] * ba, axis=-1) - r

def frame(n):
    n = n / np.linalg.norm(n)
    up = np.array([0, 1.0, 0]) if abs(n[1]) < 0.9 else np.array([1.0, 0, 0])
    t1 = np.cross(up, n); t1 /= np.linalg.norm(t1)
    t2 = np.cross(n, t1)
    return n, t1, t2

def oriented_ellipsoid(p, c, axes, radii):
    local = np.stack([(p - c) @ ax for ax in axes], axis=-1)
    return ellipsoid(local, np.zeros(3), np.array(radii))

def round_cone(p, a, b, r1, r2):
    """A capsule whose radius goes from r1 at a to r2 at b (Inigo Quilez's round cone)."""
    a = np.array(a, float); b = np.array(b, float)
    ba = b - a; l2 = ba @ ba; rr = r1 - r2; a2 = l2 - rr * rr; il2 = 1.0 / l2
    pa = p - a; y = pa @ ba; z = y - l2
    x = pa * l2 - y[..., None] * ba; x2 = (x * x).sum(-1)
    y2 = y * y * l2; z2 = z * z * l2
    k = np.sign(rr) * rr * rr * x2
    return np.where(np.sign(z) * a2 * z2 > k, np.sqrt(x2 + z2) * il2 - r2,
           np.where(np.sign(y) * a2 * y2 < k, np.sqrt(x2 + y2) * il2 - r1,
                    (np.sqrt(np.maximum(x2 * a2 * il2, 0)) + y * rr) * il2 - r1))

def rounded_cylinder(p, base, axis, radius, height, rounding):
    """A cylinder from base along axis, its edges rounded."""
    rel = p - base
    u = rel @ axis
    d = np.linalg.norm(rel - u[..., None] * axis, axis=-1)
    qx = d - radius + rounding
    qy = np.abs(u - height / 2) - height / 2 + rounding
    outside = np.sqrt(np.maximum(qx, 0) ** 2 + np.maximum(qy, 0) ** 2)
    return outside + np.minimum(np.maximum(qx, qy), 0) - rounding

class Bud:
    """One left bud in AirPods Pro 3 proportions: ear tip towards +x, outer face towards +z."""
    def __init__(self, pro):
        self.pro = pro
        self.head_c = np.array([0.16, 0.5, -0.02])
        self.head_r = np.array([0.52, 0.37, 0.41]) if pro else np.array([0.47, 0.34, 0.38])
        # The stem leans down towards the ear-tip side and a little out, tapering to its end.
        self.stem_a = np.array([-0.16, 0.4, 0.08])
        self.stem_b = np.array([0.17, -0.62, 0.13]) if pro else np.array([0.17, -0.85, 0.12])
        self.stem_r1, self.stem_r2 = (0.21, 0.175) if pro else (0.19, 0.155)
        self.stem_axis = (self.stem_b - self.stem_a) / np.linalg.norm(self.stem_b - self.stem_a)
        self.tip_axis = np.array([0.94, 0.06, -0.33]); self.tip_axis /= np.linalg.norm(self.tip_axis)

    def stem(self, p):
        q = p.copy()
        # Flatten the stem front to back about its own axis line.
        rel = q - self.stem_a
        along = rel @ self.stem_axis
        perp = rel - along[..., None] * self.stem_axis
        perp[..., 2] /= 0.86
        q = self.stem_a + along[..., None] * self.stem_axis + perp
        return round_cone(q, self.stem_a, self.stem_b, self.stem_r1, self.stem_r2)

    def body(self, p):
        head = ellipsoid(p, self.head_c, self.head_r)
        return smin(head, self.stem(p), 0.28)

    def surface_point(self, direction, origin=None):
        origin = self.head_c if origin is None else origin
        d = np.array(direction, float); d /= np.linalg.norm(d)
        lo, hi = 0.0, 2.0
        for _ in range(60):
            mid = (lo + hi) / 2
            if self.body((origin + d * mid)[None])[0] < 0: lo = mid
            else: hi = mid
        point = origin + d * lo
        return point, self.normal(point)

    def normal(self, point, e=1e-4):
        g = np.array([
            self.body((point + np.eye(3)[i] * e)[None])[0] - self.body((point - np.eye(3)[i] * e)[None])[0]
            for i in range(3)])
        return g / np.linalg.norm(g)

def polygonize(field, lo, hi, step, offset=0.0):
    xs = [np.arange(lo[i], hi[i] + step, step) for i in range(3)]
    grid = np.stack(np.meshgrid(*xs, indexing="ij"), axis=-1)
    values = field(grid.reshape(-1, 3)).reshape(grid.shape[:3]) - offset
    verts, faces, _, _ = measure.marching_cubes(values, 0.0, spacing=(step, step, step))
    verts += np.array(lo)
    e = step * 0.5
    grad = np.stack([field(verts + np.eye(3)[i] * e) - field(verts - np.eye(3)[i] * e) for i in range(3)], axis=-1)
    normals = grad / np.maximum(np.linalg.norm(grad, axis=-1, keepdims=True), 1e-9)
    # marching_cubes winds faces for the gradient pointing into the volume; flip for outward normals.
    faces = faces[:, ::-1]
    return verts.astype(np.float32), normals.astype(np.float32), faces.astype(np.uint32)

def build(pro):
    bud = Bud(pro)
    parts = []
    lo = (-0.7, bud.stem_b[1] - 0.3, -0.6); hi = (0.75, 1.05, 0.65)
    parts.append(("body", 0, polygonize(bud.body, lo, hi, 0.016)))

    def surface_patch(direction, radii, origin=None, inset=0.012, step=0.006):
        """A flattened ellipsoid lying on the body's surface, for vents, grilles and slots."""
        point, n = bud.surface_point(direction, origin)
        n_ = n / np.linalg.norm(n)
        # Long axis runs across the head, tilted up towards the back, as on Apple's buds.
        along = np.array([1.0, 0.45, 0.0]); along -= (along @ n_) * n_; along /= np.linalg.norm(along)
        across = np.cross(n_, along)
        f = lambda p: oriented_ellipsoid(p, point - n * inset, (n_, along, across), radii)
        r = max(radii) + 0.05
        return polygonize(f, point - r, point + r, step)

    # The black pill vent high on the outer face, and the dark mesh grille on the outer side.
    parts.append(("vent", 2, surface_patch((-0.15, 0.62, 0.78), (0.03, 0.15, 0.048) if pro else (0.03, 0.12, 0.04))))
    parts.append(("grille", 4, surface_patch((-0.86, 0.32, 0.42), (0.026, 0.16, 0.085) if pro else (0.026, 0.12, 0.07))))

    # The stem's end: a dark pill slot across its tip.
    end = bud.stem_b + bud.stem_axis * (bud.stem_r2 * 0.92)
    a_, t1, t2 = frame(bud.stem_axis)
    slot = lambda p: oriented_ellipsoid(p, end, (a_, np.array([0, 0, 1.0]), np.cross(a_, [0, 0, 1.0])), (0.025, 0.035, 0.09))
    parts.append(("slot", 2, polygonize(slot, end - 0.15, end + 0.15, 0.005)))

    if pro:
        # The ear tip: a silver ring where it meets the head, then a big rounded silicone tip
        # with a dark mesh nozzle on its face.
        axis = bud.tip_axis
        base, _ = bud.surface_point(axis)
        base = base - axis * 0.1
        ring = lambda p: rounded_cylinder(p, base, axis, 0.25, 0.14, 0.03)
        parts.append(("ring", 3, polygonize(ring, base - 0.4, base + 0.4, 0.008)))
        tip_base = base + axis * 0.09
        tip = lambda p: rounded_cylinder(p, tip_base, axis, 0.31, 0.36, 0.17)
        parts.append(("tip", 1, polygonize(tip, tip_base - 0.6, tip_base + 0.6, 0.01)))
        face = tip_base + axis * 0.36
        n_, t1, t2 = frame(axis)
        nozzle = lambda p: oriented_ellipsoid(p, face - axis * 0.006, (n_, t1, t2), (0.015, 0.11, 0.11))
        parts.append(("nozzle", 4, polygonize(nozzle, face - 0.2, face + 0.2, 0.005)))
    else:
        point, n = bud.surface_point((1.0, -0.05, -0.3))
        n_, t1, t2 = frame(n)
        grille = lambda p: oriented_ellipsoid(p, point - n * 0.012, (n_, t1, t2), (0.03, 0.15, 0.12))
        parts.append(("speaker", 4, polygonize(grille, point - 0.22, point + 0.22, 0.006)))

    # Centre the bud: its bounds, top of the head to the end of the stem, tip to grille.
    verts = np.concatenate([v for _, _, (v, _, _) in parts])
    centre = (verts.min(0) + verts.max(0)) / 2
    shift = (-centre).astype(np.float32)
    return [(name, mat, (v + shift, n, f)) for name, mat, (v, n, f) in parts]

def write(path, parts):
    with open(path, "wb") as out:
        out.write(b"APM1"); out.write(struct.pack("<I", len(parts)))
        for name, mat, (v, n, f) in parts:
            out.write(name.encode().ljust(16, b"\0"))
            out.write(struct.pack("<III", mat, len(v), len(f)))
            out.write(v.astype("<f4").tobytes()); out.write(n.astype("<f4").tobytes()); out.write(f.astype("<u4").tobytes())
    print(path, sum(len(v) for _, _, (v, _, _) in parts), "vertices", os.path.getsize(path) // 1024, "KB")

os.makedirs(OUT, exist_ok=True)
write(os.path.join(OUT, "pro.mesh"), build(True))
write(os.path.join(OUT, "airpods.mesh"), build(False))
