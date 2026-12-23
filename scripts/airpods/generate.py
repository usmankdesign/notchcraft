"""Builds the AirPods meshes for the connection island.

Each bud is modelled as signed distance fields: the head and stem are melted into one seamless
body with a smooth union, and the ear tip, vents and microphone ring are separate parts that sit on
its surface, each with its own material. Marching cubes turns them into meshes, with normals taken
from the field's gradient so the shading is smooth. Output: Resources/AirPods/<model>.mesh, one
left bud (ear tip pointing +x); the app mirrors it for the right one.

File format, little-endian: "APM1", part count (u32); then for each part: name (16 bytes, NUL
padded), material (u32: 0 plastic, 1 silicone, 2 black, 3 metal), vertex count, triangle count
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

class Bud:
    def __init__(self, pro):
        self.pro = pro
        self.head_c = np.array([0.12, 0.60, 0.0])
        self.head_r = np.array([0.58, 0.37, 0.41]) if pro else np.array([0.52, 0.36, 0.39])
        self.stem_a = (-0.24, 0.50, 0.0)
        self.stem_b = (-0.25, -0.72, 0.0) if pro else (-0.25, -1.02, 0.0)
        self.stem_r = 0.165 if pro else 0.15

    def body(self, p):
        head = ellipsoid(p, self.head_c, self.head_r)
        stem = capsule(p, self.stem_a, self.stem_b, self.stem_r, 0.86)
        return smin(head, stem, 0.22)

    def surface_point(self, direction):
        d = np.array(direction, float); d /= np.linalg.norm(d)
        lo, hi = 0.0, 2.0
        for _ in range(60):
            mid = (lo + hi) / 2
            if self.body((self.head_c + d * mid)[None])[0] < 0: lo = mid
            else: hi = mid
        point = self.head_c + d * lo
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
    lo = (-0.75, bud.stem_b[1] - 0.25, -0.6); hi = (0.75, 1.1, 0.6)
    parts.append(("body", 0, polygonize(bud.body, lo, hi, 0.018)))

    # The microphone ring near the stem's tip and the dark cap at its very end.
    by = bud.stem_b[1]
    def ring(p):
        stem = capsule(p, bud.stem_a, bud.stem_b, bud.stem_r + 0.006, 0.86)
        band = np.abs(p[..., 1] - (by + 0.02)) - 0.035
        return np.maximum(stem, band)
    parts.append(("mic", 3, polygonize(ring, (-0.5, by - 0.2, -0.3), (0.0, by + 0.2, 0.3), 0.008)))
    def cap(p):
        stem = capsule(p, bud.stem_a, bud.stem_b, bud.stem_r + 0.004, 0.86)
        return np.maximum(stem, (by - bud.stem_r * 0.72) - p[..., 1])
    parts.append(("micEnd", 2, polygonize(cap, (-0.5, by - 0.25, -0.3), (0.0, by, 0.3), 0.008)))

    def pill(direction, length, width, depth=0.035):
        point, n = bud.surface_point(direction)
        n_, t1, t2 = frame(n)
        # Long axis follows the surface roughly from front-bottom to back-top.
        f = lambda p: oriented_ellipsoid(p, point - n * 0.012, (n_, t1, t2), (depth, length, width))
        r = max(length, width) + 0.05
        return polygonize(f, point - r, point + r, 0.006)

    # Vents: a pill on the outer face, and on the Pro a smaller one on top.
    parts.append(("vent", 2, pill((-0.45, 0.6, 0.75), 0.11, 0.045)))
    if pro:
        parts.append(("ventTop", 2, pill((0.35, 0.95, 0.25), 0.075, 0.032)))
        # The ear tip: grey silicone pointing inwards and back, with a dark nozzle.
        point, n = bud.surface_point((1.0, -0.2, -0.55))
        axis = np.array([0.82, -0.12, -0.56]); axis /= np.linalg.norm(axis)
        a, t1, t2 = frame(axis)
        centre = point + axis * 0.02
        tip = lambda p: smin(
            oriented_ellipsoid(p, centre, (a, t1, t2), (0.16, 0.21, 0.21)),
            oriented_ellipsoid(p, centre + axis * 0.07, (a, t1, t2), (0.11, 0.17, 0.17)), 0.06)
        parts.append(("tip", 1, polygonize(tip, centre - 0.45, centre + 0.45, 0.01)))
        nozzle_c = centre + axis * 0.17
        nozzle = lambda p: oriented_ellipsoid(p, nozzle_c, (a, t1, t2), (0.02, 0.07, 0.07))
        parts.append(("nozzle", 2, polygonize(nozzle, nozzle_c - 0.15, nozzle_c + 0.15, 0.005)))
    else:
        # The speaker grille where the bud sits in the ear.
        point, n = bud.surface_point((1.0, -0.05, -0.3))
        n_, t1, t2 = frame(n)
        grille = lambda p: oriented_ellipsoid(p, point - n * 0.012, (n_, t1, t2), (0.03, 0.13, 0.11))
        parts.append(("grille", 2, polygonize(grille, point - 0.2, point + 0.2, 0.006)))

    # Centre the bud vertically.
    top = bud.head_c[1] + bud.head_r[1]
    bottom = by - bud.stem_r
    shift = np.array([0, -(top + bottom) / 2, 0], np.float32)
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
