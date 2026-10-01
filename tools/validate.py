"""tools/validate.py: gameplay checks for the baked arenas.

Inputs: tools/out/nav.json (written by `lune run tools/build sync|bake`) and one part dump per
arena (`lune run tools/dump badie.rblx.rbxl Workspace.World.Arenas.ArenaN tools/out/ArenaN.json`).

Checks
  * every enemy lane (spawn -> points -> straight at the Baddie) keeps CLEAR studs from anything
    collidable in the enemy body band (BOSS_CLEAR on boss lanes)
  * enemy spawn pads and player spawn spots are free
  * players can walk (or hop low walls) everywhere inside the ring: no sealed-off pockets
  * part / light / particle budgets
Exit code 1 when an error is found.
"""
import json
import math
import sys
from collections import deque

CLEAR = 3.2  # studs of free space either side of a lane centre line (normal enemies)
BOSS_CLEAR = 4.8  # boss lanes (Meatballo's root is 8.8 studs wide)
BAND = (0.45, 6.0)  # enemy bodies live between these heights above the floor
PLAYER_HOP = 3.6  # players hop over anything lower than this
STAGE_STOP = 8.5  # enemies stop this far from the centre (reach + stage radius)
BUDGET = {"parts": 1500, "lights": 48, "emitters": 16}
BARRIER_GROUP = "ArenaBarrier"
GUARD_GROUP = "EnemyGuard"  # blocks enemies only
DESTINATION = {"Stage", "StageRim"}  # enemies walk up to her stage and stop there


def corners(p):
    (px, py, pz), r, (sx, sy, sz) = p["p"], p["r"], p["s"]
    X, Y, Z = r[0:3], r[3:6], r[6:9]
    out = []
    for a in (-0.5, 0.5):
        for b in (-0.5, 0.5):
            for c in (-0.5, 0.5):
                out.append(
                    (
                        px + X[0] * sx * a + Y[0] * sy * b + Z[0] * sz * c,
                        py + X[1] * sx * a + Y[1] * sy * b + Z[1] * sz * c,
                        pz + X[2] * sx * a + Y[2] * sy * b + Z[2] * sz * c,
                    )
                )
    return out


def hull(points):
    pts = sorted(set((round(x, 4), round(z, 4)) for x, z in points))
    if len(pts) <= 2:
        return pts

    def cross(o, a, b):
        return (a[0] - o[0]) * (b[1] - o[1]) - (a[1] - o[1]) * (b[0] - o[0])

    lower, upper = [], []
    for p in pts:
        while len(lower) >= 2 and cross(lower[-2], lower[-1], p) <= 0:
            lower.pop()
        lower.append(p)
    for p in reversed(pts):
        while len(upper) >= 2 and cross(upper[-2], upper[-1], p) <= 0:
            upper.pop()
        upper.append(p)
    return lower[:-1] + upper[:-1]


def seg_seg_dist(a, b, c, d):
    def dot(u, v):
        return u[0] * v[0] + u[1] * v[1]

    def sub(u, v):
        return (u[0] - v[0], u[1] - v[1])

    def pt_seg(p, a, b):
        ab = sub(b, a)
        L = dot(ab, ab)
        t = 0 if L == 0 else max(0, min(1, dot(sub(p, a), ab) / L))
        q = (a[0] + ab[0] * t, a[1] + ab[1] * t)
        return math.hypot(p[0] - q[0], p[1] - q[1])

    def inter(a, b, c, d):
        def orient(p, q, r):
            return (q[0] - p[0]) * (r[1] - p[1]) - (q[1] - p[1]) * (r[0] - p[0])

        o1, o2, o3, o4 = orient(a, b, c), orient(a, b, d), orient(c, d, a), orient(c, d, b)
        return (o1 > 0) != (o2 > 0) and (o3 > 0) != (o4 > 0)

    if inter(a, b, c, d):
        return 0.0
    return min(pt_seg(a, c, d), pt_seg(b, c, d), pt_seg(c, a, b), pt_seg(d, a, b))


def point_in_poly(p, poly):
    inside = False
    n = len(poly)
    for i in range(n):
        a, b = poly[i], poly[(i + 1) % n]
        if (a[1] > p[1]) != (b[1] > p[1]):
            x = a[0] + (p[1] - a[1]) * (b[0] - a[0]) / (b[1] - a[1])
            if x > p[0]:
                inside = not inside
    return inside


def seg_poly_dist(a, b, poly):
    if len(poly) >= 3 and (point_in_poly(a, poly) or point_in_poly(b, poly)):
        return 0.0
    best = math.inf
    for i in range(len(poly)):
        best = min(best, seg_seg_dist(a, b, poly[i], poly[(i + 1) % len(poly)]))
    return best


class Obstacle:
    def __init__(self, part, ground):
        cs = corners(part)
        ys = [c[1] - ground for c in cs]
        self.bottom, self.top = min(ys), max(ys)
        self.poly = hull([(c[0], c[2]) for c in cs])
        r = part["r"]
        if part["shape"] == "Cylinder" and abs(r[1]) > 0.99:
            # upright cylinder (axis = local X pointing up): a 12-gon, not its bounding square
            rad = min(part["s"][1], part["s"][2]) / 2
            cx, cz = part["p"][0], part["p"][2]
            self.poly = [(cx + rad * math.cos(k * math.pi / 6), cz + rad * math.sin(k * math.pi / 6)) for k in range(12)]
        xs = [q[0] for q in self.poly]
        zs = [q[1] for q in self.poly]
        self.cx, self.cz = (min(xs) + max(xs)) / 2, (min(zs) + max(zs)) / 2
        self.rad = math.hypot(max(xs) - min(xs), max(zs) - min(zs)) / 2
        self.name = part["n"]
        self.path = part["path"]

    def near(self, a, b, margin):
        # cheap circle-vs-segment rejection
        ax, az = a
        bx, bz = b
        dx, dz = bx - ax, bz - az
        L = dx * dx + dz * dz
        t = 0 if L == 0 else max(0, min(1, ((self.cx - ax) * dx + (self.cz - az) * dz) / L))
        qx, qz = ax + dx * t, az + dz * t
        return math.hypot(self.cx - qx, self.cz - qz) <= self.rad + margin


def blocking(parts, ground, lo, hi, players=False):
    out = []
    for p in parts:
        if not p["cc"] or p.get("cg") == BARRIER_GROUP:
            continue
        if players and p.get("cg") == GUARD_GROUP:
            continue
        ob = Obstacle(p, ground)
        if ob.top > lo and ob.bottom < hi:
            out.append(ob)
    return out


def check_arena(nav, dump, report):
    name = f'{nav["name"]} ({nav["mapId"]})'
    errors, warns = [], []
    ox, oy, oz = nav["origin"]
    R = nav["radius"]
    parts = dump["parts"]
    enemy_obs = [ob for ob in blocking(parts, oy, *BAND) if ob.name not in DESTINATION]

    # budgets
    n_parts, n_lights, n_em = len(parts), len(dump["lights"]), len(dump["emitters"])
    for key, n in (("parts", n_parts), ("lights", n_lights), ("emitters", n_em)):
        if n > BUDGET[key]:
            warns.append(f"{key}: {n} > budget {BUDGET[key]}")

    # lanes (without dedicated boss lanes, bosses can take any lane)
    has_boss_lanes = any(ln["boss"] for ln in nav["lanes"])
    for li, ln in enumerate(nav["lanes"]):
        clear = BOSS_CLEAR if (ln["boss"] or not has_boss_lanes) else CLEAR
        pts = [ln["spawn"]] + ln["points"]
        flat = [(p[0], p[2]) for p in pts]
        last = flat[-1]
        dx, dz = ox - last[0], oz - last[1]
        dist = math.hypot(dx, dz)
        if dist > STAGE_STOP:
            flat.append((last[0] + dx / dist * (dist - STAGE_STOP), last[1] + dz / dist * (dist - STAGE_STOP)))
        for si in range(len(flat) - 1):
            a, b = flat[si], flat[si + 1]
            for ob in enemy_obs:
                if not ob.near(a, b, clear):
                    continue
                d = seg_poly_dist(a, b, ob.poly)
                if d < clear:
                    errors.append(
                        f"lane {li + 1} (gate {ln['gate']}) segment {si + 1}: {d:.1f} studs from {ob.path.split('.')[-1]} (needs {clear})"
                    )
        # every point inside the ring (or in the tunnel for the spawn)
        for p in ln["points"]:
            if math.hypot(p[0] - ox, p[2] - oz) > R - 4:
                errors.append(f"lane {li + 1}: point outside the arena ring")

    # collidable but CanQuery = false: in-game spherecasts can't see it (only barrier groups,
    # which ArenaNav's footprints / canWalk handle, may do that)
    for p in parts:
        if p["cc"] and not p.get("cq", True) and p.get("cg") not in (BARRIER_GROUP, GUARD_GROUP):
            ob = Obstacle(p, oy)
            if ob.top > BAND[0] and ob.bottom < BAND[1] and math.hypot(p["p"][0] - ox, p["p"][2] - oz) < R:
                warns.append(f"{p['n']} blocks enemies but raycasts can't see it (CanQuery off)")

    # enemy spawn pads
    for ln in nav["lanes"]:
        s = (ln["spawn"][0], ln["spawn"][2])
        for ob in enemy_obs:
            if ob.near(s, s, 5) and seg_poly_dist(s, s, ob.poly) < 5:
                errors.append(f"enemy spawn at gate {ln['gate']} blocked by {ob.name}")

    # player spawns
    player_obs = blocking(parts, oy, 0.45, 6.5, players=True)
    for i, sp in enumerate(nav["spawns"]):
        s = (sp[0], sp[2])
        for ob in player_obs:
            if ob.near(s, s, 2) and seg_poly_dist(s, s, ob.poly) < 2:
                errors.append(f"player spawn {i + 1} blocked by {ob.name}")
        if math.hypot(sp[0] - ox, sp[2] - oz) > R - 6:
            errors.append(f"player spawn {i + 1} outside the ring")

    # spawn sightlines: nothing taller than the defence ring right in front of a fresh spawn
    view_obs = []
    for p in parts:
        if p["t"] > 0.5 or p.get("cg") in (BARRIER_GROUP, GUARD_GROUP):
            continue
        ob = Obstacle(p, oy)
        if ob.top > 4.5 and ob.bottom < 10:  # eye/camera height band
            view_obs.append(ob)
    for i, sp in enumerate(nav["spawns"]):
        dx, dz = sp[0] - ox, sp[2] - oz
        d = math.hypot(dx, dz)
        a = (sp[0] - dx / d * 6, sp[2] - dz / d * 6)  # where a 3rd person camera sits
        b = (sp[0] + dx / d * 24, sp[2] + dz / d * 24)
        for ob in view_obs:
            if ob.near(a, b, 0.6) and seg_poly_dist(a, b, ob.poly) < 0.6:
                warns.append(f"player spawn {i + 1} looks straight into {ob.name}")
                break

    # every ramp must land on a walkable platform at its top (perches stay reachable)
    tops = []
    for p in parts:
        if p["cc"] and p.get("cg") != GUARD_GROUP and p["shape"] != "Wedge":
            ob = Obstacle(p, oy)
            tops.append(ob)
    for p in parts:
        if p["shape"] != "Wedge" or not p["cc"]:
            continue
        (px, py, pz), r, (sx, sy, sz) = p["p"], p["r"], p["s"]
        Y, Z = r[3:6], r[6:9]
        # a wedge is tall at local +Z: its top edge middle, and a point one stud past it
        ex = px + Y[0] * sy / 2 + Z[0] * (sz / 2 + 1)
        ey = py + Y[1] * sy / 2 + Z[1] * (sz / 2 + 1) - oy
        ez = pz + Y[2] * sy / 2 + Z[2] * (sz / 2 + 1)
        if ey < 2:
            continue  # a sail, a roof... not a ramp
        landed = any(
            ob.top - 0.8 <= ey <= ob.top + 0.4 and seg_poly_dist((ex, ez), (ex, ez), ob.poly) == 0
            for ob in tops
            if ob.near((ex, ez), (ex, ez), 0.5)
        )
        if not landed:
            errors.append(f"{p['n']} at {math.degrees(math.atan2(pz - oz, px - ox)) % 360:.0f} deg leads nowhere (top {ey:.1f})")

    # player connectivity (1 stud grid inside the ring)
    walls = [ob for ob in player_obs if ob.top >= PLAYER_HOP]
    size = int(R) - 2
    blocked = set()
    for ob in walls:
        xs = [q[0] - ox for q in ob.poly]
        zs = [q[1] - oz for q in ob.poly]
        for gx in range(math.floor(min(xs)) - 1, math.ceil(max(xs)) + 2):
            for gz in range(math.floor(min(zs)) - 1, math.ceil(max(zs)) + 2):
                if abs(gx) > size or abs(gz) > size:
                    continue
                c = (gx + ox, gz + oz)
                if seg_poly_dist(c, c, ob.poly) < 0.9:
                    blocked.add((gx, gz))
    free = set()
    for gx in range(-size, size + 1):
        for gz in range(-size, size + 1):
            if gx * gx + gz * gz <= (R - 3) ** 2 and (gx, gz) not in blocked:
                free.add((gx, gz))
    start = (round(nav["spawns"][0][0] - ox), round(nav["spawns"][0][2] - oz))
    seen = set()
    if start in free:
        q = deque([start])
        seen.add(start)
        while q:
            x, z = q.popleft()
            for n in ((x + 1, z), (x - 1, z), (x, z + 1), (x, z - 1)):
                if n in free and n not in seen:
                    seen.add(n)
                    q.append(n)
    pockets = len(free) - len(seen)
    if not seen:
        errors.append("player spawn 1 is inside a wall (connectivity check)")
    elif pockets > 60:
        # group the unreachable cells into regions and say where they are
        rest = free - seen
        regions = []
        while rest:
            cell = rest.pop()
            q, region = deque([cell]), [cell]
            while q:
                x, z = q.popleft()
                for n in ((x + 1, z), (x - 1, z), (x, z + 1), (x, z - 1)):
                    if n in rest:
                        rest.remove(n)
                        region.append(n)
                        q.append(n)
            regions.append(region)
        regions.sort(key=len, reverse=True)
        where = []
        for reg in regions[:3]:
            cx = sum(c[0] for c in reg) / len(reg)
            cz = sum(c[1] for c in reg) / len(reg)
            where.append(f"{len(reg)} at {math.degrees(math.atan2(cz, cx)) % 360:.0f} deg r {math.hypot(cx, cz):.0f}")
        warns.append(f"{pockets} sq studs of floor are walled off from the spawn ({'; '.join(where)})")
    for i, sp in enumerate(nav["spawns"]):
        c = (round(sp[0] - ox), round(sp[2] - oz))
        if c not in seen:
            errors.append(f"player spawn {i + 1} can't walk to spawn 1")

    report.append(
        f"{name}: {n_parts} parts, {n_lights} lights, {n_em} emitters, {len(nav['lanes'])} lanes, "
        f"{len(enemy_obs)} enemy obstacles, walkable {len(seen)} sq studs"
    )
    for e in errors:
        report.append(f"  ERROR {e}")
    for w in warns:
        report.append(f"  warn  {w}")
    return len(errors)


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else "tools/out"
    nav = json.load(open(f"{out}/nav.json"))
    report, errs = [], 0
    for a in nav:
        dump = json.load(open(f"{out}/{a['name']}.json"))
        errs += check_arena(a, dump, report)
    print("\n".join(report))
    print(f"\n{errs} error(s)")
    sys.exit(1 if errs else 0)


if __name__ == "__main__":
    main()
