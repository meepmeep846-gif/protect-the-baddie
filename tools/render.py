"""tools/render.py: a small numpy ray tracer for dumped arena parts (tools/dump.luau output).

It is a preview, not Roblox's renderer: boxes / cylinders / balls / wedges, sun + ambient +
point lights, hard sun shadows, neon glow, simple atmosphere. Good enough to judge layout,
composition, colour and lighting without opening Studio.

  python3 tools/render.py dump.json out.png --view top
  python3 tools/render.py dump.json out.png --cam 0,40,-120 --look 0,0,0 --fov 70
  (camera coordinates are relative to the arena origin)
"""
import argparse
import json
import math

import numpy as np
from PIL import Image, ImageFilter

EPS = 1e-4


def norm(v):
    n = np.linalg.norm(v, axis=-1, keepdims=True)
    return v / np.maximum(n, 1e-9)


class Scene:
    def __init__(self, data, origin):
        self.parts = []
        for p in data["parts"]:
            if p["t"] >= 0.97:
                continue
            pos = np.array(p["p"]) - origin
            R = np.array(p["r"]).reshape(3, 3)  # rows: XVector, YVector, ZVector
            size = np.array(p["s"])
            self.parts.append(
                dict(
                    pos=pos,
                    R=R,
                    h=size / 2,
                    shape=p["shape"],
                    color=np.array(p["c"]),
                    mat=p["m"],
                    t=p["t"],
                    shadow=p.get("sh", True),
                    radius=float(np.linalg.norm(size) / 2),
                )
            )
        self.lights = []
        for l in data.get("lights", []):
            self.lights.append(dict(pos=np.array(l["p"]) - origin, color=np.array(l["c"]), range=l["range"], b=l["b"]))

    def intersect(self, o, d, tmax=None, opaque_only=False, shadow_only=False):
        """o, d: (N,3). Returns t (N,), normal (N,3), part index (N,) for closest hit."""
        n = o.shape[0]
        best = np.full(n, np.inf if tmax is None else 0.0)
        if tmax is not None:
            best[:] = tmax
        nrm = np.zeros((n, 3))
        idx = np.full(n, -1)
        for i, p in enumerate(self.parts):
            if opaque_only and p["t"] > 0.3:
                continue
            if shadow_only and (not p["shadow"] or p["t"] > 0.3):
                continue
            # bounding sphere cull
            oc = p["pos"] - o
            tca = np.einsum("ij,ij->i", oc, d)
            d2 = np.einsum("ij,ij->i", oc, oc) - tca * tca
            m = (d2 <= p["radius"] ** 2) & (tca + p["radius"] > EPS) & (tca - p["radius"] < best)
            if not m.any():
                continue
            sel = np.nonzero(m)[0]
            R = p["R"]
            ol = (o[sel] - p["pos"]) @ R.T
            dl = d[sel] @ R.T
            t, nl = hit_local(p["shape"], p["h"], ol, dl)
            ok = (t > EPS) & (t < best[sel])
            if not ok.any():
                continue
            s2 = sel[ok]
            best[s2] = t[ok]
            nrm[s2] = nl[ok] @ R
            idx[s2] = i
        return best, nrm, idx


def hit_local(shape, h, o, d):
    n = o.shape[0]
    with np.errstate(divide="ignore", invalid="ignore"):
        if shape == "Ball":
            r = h.min()
            b = np.einsum("ij,ij->i", o, d)
            c = np.einsum("ij,ij->i", o, o) - r * r
            disc = b * b - c
            t = np.where(disc >= 0, -b - np.sqrt(np.maximum(disc, 0)), np.inf)
            t = np.where(t > EPS, t, np.inf)
            nl = norm(o + d * np.where(np.isfinite(t), t, 0)[:, None])
            return t, nl
        if shape == "Cylinder":
            r = min(h[1], h[2])
            hx = h[0]
            a = d[:, 1] ** 2 + d[:, 2] ** 2
            b = 2 * (o[:, 1] * d[:, 1] + o[:, 2] * d[:, 2])
            c = o[:, 1] ** 2 + o[:, 2] ** 2 - r * r
            disc = b * b - 4 * a * c
            ts = np.where((disc >= 0) & (a > 1e-12), (-b - np.sqrt(np.maximum(disc, 0))) / (2 * a), np.inf)
            xs = o[:, 0] + d[:, 0] * ts
            ts = np.where((np.abs(xs) <= hx) & (ts > EPS), ts, np.inf)
            tc = np.full(n, np.inf)
            ncap = np.zeros(n)
            for sgn in (-1, 1):
                tt = (sgn * hx - o[:, 0]) / d[:, 0]
                yy = o[:, 1] + d[:, 1] * tt
                zz = o[:, 2] + d[:, 2] * tt
                good = (tt > EPS) & (yy * yy + zz * zz <= r * r) & (tt < tc)
                tc = np.where(good, tt, tc)
                ncap = np.where(good, sgn, ncap)
            t = np.minimum(ts, tc)
            p = o + d * np.where(np.isfinite(t), t, 0)[:, None]
            side = ts <= tc
            nl = np.zeros((n, 3))
            nl[:, 1] = np.where(side, p[:, 1], 0)
            nl[:, 2] = np.where(side, p[:, 2], 0)
            nl[:, 0] = np.where(side, 0, ncap)
            return t, norm(nl)
        # box (+ wedge half-space)
        t1 = (-h - o) / d
        t2 = (h - o) / d
        tn = np.minimum(t1, t2)
        tf = np.maximum(t1, t2)
        tn = np.where(np.isnan(tn), -np.inf, tn)
        tf = np.where(np.isnan(tf), np.inf, tf)
        axis = np.argmax(tn, axis=1)
        tmin = tn[np.arange(n), axis]
        tmax = tf.min(axis=1)
        nl = np.zeros((n, 3))
        nl[np.arange(n), axis] = -np.sign(d[np.arange(n), axis])
        if shape == "Wedge":
            # solid where y/hy <= z/hz  (slope rises toward +Z)
            pn = np.array([0.0, 1.0 / h[1], -1.0 / h[2]])
            pn = pn / np.linalg.norm(pn)
            denom = d @ pn
            dist = o @ pn
            tp = -dist / denom
            entering = denom < 0
            inside0 = dist <= 0
            # entering the half-space
            use = entering & (tp > tmin)
            tmin = np.where(use, tp, tmin)
            nl = np.where(use[:, None], pn[None, :], nl)
            # leaving the half-space
            tmax = np.where(~entering & (denom != 0), np.minimum(tmax, tp), tmax)
            tmax = np.where((denom == 0) & ~inside0, -np.inf, tmax)
        t = np.where((tmax >= tmin) & (tmin > EPS), tmin, np.inf)
        return t, nl


MAT_SPEC = {
    "Glass": 0.5, "Ice": 0.4, "Metal": 0.35, "DiamondPlate": 0.3, "Marble": 0.25, "Neon": 0.0,
    "SmoothPlastic": 0.15, "Foil": 0.4, "Plastic": 0.1,
}
MAT_NOISE = {
    "Grass": 0.10, "Sand": 0.07, "Rock": 0.10, "Basalt": 0.10, "Slate": 0.08, "Cobblestone": 0.12,
    "WoodPlanks": 0.08, "Wood": 0.06, "Brick": 0.1, "Ground": 0.1, "Concrete": 0.06, "Fabric": 0.05,
    "Pebble": 0.1, "Mud": 0.08, "CrackedLava": 0.15, "Asphalt": 0.06, "Granite": 0.08, "Marble": 0.04,
    "Salt": 0.05, "Limestone": 0.06, "Sandstone": 0.07, "LeafyGrass": 0.12, "Snow": 0.03,
}


def hash_noise(p):
    q = np.floor(p * 1.7)
    v = np.sin(q[:, 0] * 12.9898 + q[:, 1] * 78.233 + q[:, 2] * 37.719) * 43758.5453
    return v - np.floor(v)


def render(data, args):
    origin = np.array(data.get("attrs", {}).get("Origin", [0, 0, 0]), dtype=float)
    scene = Scene(data, origin)
    L = data.get("lighting") or {}
    W, H = args.width, args.height
    clock = L.get("ClockTime", 14)
    # sun direction from clock time (east = +X, rises at 6, sets at 18)
    ang = (clock - 6) / 12 * math.pi
    night = clock < 6 or clock > 18
    if night:
        ang = ((clock + 12) % 24 - 6) / 12 * math.pi  # moon
    elev = max(0.18, math.sin(ang)) if 0 < ang < math.pi else 0.18
    sun = norm(np.array([math.cos(ang), elev * 1.4, 0.45]))
    brightness = L.get("Brightness", 2) * (0.35 if night else 1)
    amb = np.array(L.get("Ambient", [0.4, 0.4, 0.45]))
    oamb = np.array(L.get("OutdoorAmbient", [0.5, 0.5, 0.55]))
    atmo = np.array(L.get("AtmoColor", [0.8, 0.85, 0.95]))
    decay = np.array(L.get("AtmoDecay", [0.5, 0.6, 0.8]))
    density = L.get("AtmoDensity", 0.3)
    tint = np.array(L.get("Tint", [1, 1, 1]))
    sat = L.get("Saturation", 0)
    contrast = L.get("Contrast", 0)

    if args.view == "top":
        span = args.span
        xs = np.linspace(-span, span, W)
        zs = np.linspace(-span * H / W, span * H / W, H)
        X, Z = np.meshgrid(xs, zs)
        o = np.stack([X.ravel(), np.full(X.size, 200.0), Z.ravel()], axis=1)
        d = np.tile(np.array([0.0, -1.0, 0.0]), (o.shape[0], 1))
        # a slight tilt so walls read
        d = norm(d + np.array([0.0, 0.0, 0.0]))
    else:
        cam = np.array([float(v) for v in args.cam.split(",")])
        look = np.array([float(v) for v in args.look.split(",")])
        fwd = norm(look - cam)
        right = norm(np.cross(fwd, np.array([0.0, 1.0, 0.0])))
        up = np.cross(right, fwd)
        fov = math.radians(args.fov)
        sx = math.tan(fov / 2)
        sy = sx * H / W
        u = np.linspace(-sx, sx, W)
        v = np.linspace(sy, -sy, H)
        U, Vv = np.meshgrid(u, v)
        d = norm(fwd[None, :] + U.ravel()[:, None] * right[None, :] + Vv.ravel()[:, None] * up[None, :])
        o = np.tile(cam, (d.shape[0], 1))

    t, nrm, idx = scene.intersect(o, d)
    hit = idx >= 0
    img = np.zeros((o.shape[0], 3))
    # sky
    sky_t = np.clip(d[:, 1] * 1.5 + 0.2, 0, 1)[:, None]
    zenith = decay * (0.25 if night else 0.9)
    horizon = atmo * (0.35 if night else 1.0)
    img[:] = horizon * (1 - sky_t) + zenith * sky_t

    hp = o + d * np.where(hit, t, 0)[:, None]
    cols = np.zeros((o.shape[0], 3))
    mats = np.array([scene.parts[i]["mat"] if i >= 0 else "" for i in idx])
    for i in np.unique(idx[hit]):
        cols[idx == i] = scene.parts[i]["color"]
    n = nrm
    # face the normal toward the camera
    flip = np.einsum("ij,ij->i", n, d) > 0
    n[flip] *= -1

    # shadows
    sh = np.ones(o.shape[0])
    if args.shadows and hit.any():
        hi = np.nonzero(hit)[0]
        so = hp[hi] + n[hi] * 0.05
        sd = np.tile(sun, (len(hi), 1))
        st, _, sidx = scene.intersect(so, sd, shadow_only=True)
        sh[hi] = np.where(sidx >= 0, 0.0, 1.0)

    ndl = np.clip(n @ sun, 0, 1)
    up_amt = np.clip(n[:, 1] * 0.5 + 0.5, 0, 1)[:, None]
    ambient = amb * (1 - up_amt) + oamb * up_amt
    light = ambient * 0.9 + (brightness * 0.42) * (ndl * sh)[:, None] * np.array([1.0, 0.97, 0.92])
    # point lights (no shadows)
    for lt in scene.lights:
        to = lt["pos"][None, :] - hp
        dist = np.linalg.norm(to, axis=1)
        m = hit & (dist < lt["range"])
        if not m.any():
            continue
        ldir = to[m] / dist[m][:, None]
        fall = (1 - dist[m] / lt["range"]) ** 2
        lam = np.clip(np.einsum("ij,ij->i", n[m], ldir), 0, 1) * 0.7 + 0.3
        light[m] += (lt["color"] * lt["b"] * 0.55)[None, :] * (fall * lam)[:, None]

    noise = hash_noise(hp + n * 0.3)
    shaded = cols * light
    for mname, amp in MAT_NOISE.items():
        m = hit & (mats == mname)
        if m.any():
            shaded[m] *= (1 - amp + 2 * amp * noise[m])[:, None]
    # specular-ish highlight
    for mname, spec in MAT_SPEC.items():
        m = hit & (mats == mname)
        if m.any() and spec > 0:
            refl = d[m] - 2 * np.einsum("ij,ij->i", d[m], n[m])[:, None] * n[m]
            s = np.clip(refl @ sun, 0, 1) ** 24 * spec * sh[m] * brightness * 0.5
            shaded[m] += s[:, None]
    neon = hit & (mats == "Neon")
    shaded[neon] = cols[neon] * 1.35 + 0.08
    img[hit] = shaded[hit]

    # one layer of transparency: re-trace through semi-transparent parts
    trans = np.array([scene.parts[i]["t"] if i >= 0 else 0 for i in idx])
    tm = hit & (trans > 0.05)
    if tm.any():
        ti = np.nonzero(tm)[0]
        t2, n2, i2 = scene.intersect(hp[ti] + d[ti] * 0.05, d[ti], opaque_only=True)
        behind = img[ti].copy()
        h2 = i2 >= 0
        bc = np.array([scene.parts[j]["color"] if j >= 0 else [0, 0, 0] for j in i2])
        nd2 = np.clip(np.abs(n2 @ sun), 0, 1)
        behind_col = bc * (ambient[ti] * 0.9 + brightness * 0.42 * nd2[:, None])
        sky_b = horizon * (1 - sky_t[ti]) + zenith * sky_t[ti]
        behind = np.where(h2[:, None], behind_col, sky_b)
        a = trans[ti][:, None]
        img[ti] = img[ti] * (1 - a) + behind * a

    # atmosphere / fog
    if hit.any():
        dist = np.where(hit, t, 0)
        fog = 1 - np.exp(-dist * density * 0.0055)
        fogc = atmo * (0.3 if night else 0.85)
        img[hit] = img[hit] * (1 - fog[hit, None]) + fogc * fog[hit, None]

    # colour grading
    img = img * tint
    lum = img @ np.array([0.299, 0.587, 0.114])
    img = lum[:, None] + (img - lum[:, None]) * (1 + sat)
    img = (img - 0.5) * (1 + contrast) + 0.5
    img = np.clip(img, 0, 1)
    out = (img.reshape(H, W, 3) ** (1 / 1.15) * 255).astype(np.uint8)
    im = Image.fromarray(out)
    # bloom from neon
    glow = np.zeros((H, W, 3))
    nm = neon.reshape(H, W)
    glow[nm] = np.clip(cols.reshape(H, W, 3)[nm] * 255, 0, 255)
    g = Image.fromarray(glow.astype(np.uint8)).filter(ImageFilter.GaussianBlur(radius=max(2, W // 160)))
    im = Image.fromarray(np.clip(np.asarray(im).astype(float) + np.asarray(g).astype(float) * 0.55, 0, 255).astype(np.uint8))
    return im


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("dump")
    ap.add_argument("out")
    ap.add_argument("--view", default="persp", choices=["persp", "top"])
    ap.add_argument("--cam", default="0,55,-135")
    ap.add_argument("--look", default="0,0,0")
    ap.add_argument("--fov", type=float, default=70)
    ap.add_argument("--span", type=float, default=120)
    ap.add_argument("--width", type=int, default=800)
    ap.add_argument("--height", type=int, default=500)
    ap.add_argument("--shadows", type=int, default=1)
    args = ap.parse_args()
    data = json.load(open(args.dump))
    render(data, args).save(args.out)
    print("wrote", args.out)


if __name__ == "__main__":
    main()
