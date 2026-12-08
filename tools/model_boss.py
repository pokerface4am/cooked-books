"""Procedurally model the PSX-style boss character and export assets/3d/characters/boss.glb.

Run with Blender 4.5 (see tools/model_boss.cmd):
    blender --background --factory-startup --python tools/model_boss.py -- [--out path/to/boss.glb]

Everything is built from code: lofted low-poly rings (chamfered rectangles / hexagons), flat-shaded,
one plain-colour material per part, hard-skinned (each vertex weight 1.0 on exactly one bone).
Blender space: +Z up, character faces -Y (left side at +X). The glTF exporter turns that into
+Y up, facing +Z, which is what Godot expects (model feet at origin).

Animations (30 fps, built procedurally frame by frame so loops are seamless):
    Walk 1.0 s, Idle 2.0 s, Talk 1.5 s.
"""

import math
import os
import sys

import bmesh
import bpy
from mathutils import Quaternion, Vector

FPS = 30
REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_OUT = os.path.join(REPO, "assets", "3d", "characters", "boss.glb")

# --------------------------------------------------------------------------------------------
# Palette (sRGB hex). Blender wants linear values; converted in make_material().
# --------------------------------------------------------------------------------------------
COLORS = {
    "Suit": "2a2a30",
    "Shirt": "e6e3da",
    "Tie": "7a1c1c",
    "Skin": "d9a883",
    "Hair": "3a322c",
    "Shoe": "17120f",
    "Feature": "1c1412",  # eyes, brows
    "Mouth": "4a1f1c",
}

# --------------------------------------------------------------------------------------------
# Skeleton: name -> (head, tail, parent). Metres, Blender space.
# --------------------------------------------------------------------------------------------
ARM_X = 0.27
LEG_X = 0.10
BONES = [
    ("Root", (0, 0, 0), (0, 0, 0.2), None),
    ("Hips", (0, 0, 0.95), (0, 0, 1.05), "Root"),
    ("Spine", (0, 0, 1.05), (0, 0, 1.22), "Hips"),
    ("Chest", (0, 0, 1.22), (0, 0, 1.47), "Spine"),
    ("Neck", (0, 0, 1.47), (0, 0, 1.57), "Chest"),
    ("Head", (0, 0, 1.57), (0, 0, 1.80), "Neck"),
    ("Jaw", (0, -0.09, 1.612), (0, -0.13, 1.612), "Head"),
]
for side, sx in (("L", 1.0), ("R", -1.0)):
    BONES += [
        (f"Shoulder_{side}", (0.05 * sx, 0, 1.42), (ARM_X * sx, 0, 1.43), "Chest"),
        (f"UpperArm_{side}", (ARM_X * sx, 0, 1.43), (ARM_X * sx, 0, 1.16), f"Shoulder_{side}"),
        (f"LowerArm_{side}", (ARM_X * sx, 0, 1.16), (ARM_X * sx, 0, 0.90), f"UpperArm_{side}"),
        (f"Hand_{side}", (ARM_X * sx, 0, 0.90), (ARM_X * sx, 0, 0.79), f"LowerArm_{side}"),
        (f"UpperLeg_{side}", (LEG_X * sx, 0, 0.92), (LEG_X * sx, 0, 0.50), "Hips"),
        (f"LowerLeg_{side}", (LEG_X * sx, 0, 0.50), (LEG_X * sx, 0, 0.09), f"UpperLeg_{side}"),
        (f"Foot_{side}", (LEG_X * sx, 0, 0.09), (LEG_X * sx, -0.14, 0.03), f"LowerLeg_{side}"),
    ]
BONE_NAMES = [b[0] for b in BONES]

THIGH_LEN = 0.92 - 0.50
SHIN_LEN = 0.50 - 0.09


# --------------------------------------------------------------------------------------------
# Geometry helpers
# --------------------------------------------------------------------------------------------
def crect(z, cx, cy, rx, ry, ch=0.35, zf=None):
    """Chamfered rectangle ring (8 verts, CCW seen from +Z). zf(x, y) overrides z per vertex."""
    c = ch * min(rx, ry)
    pts = [(-rx + c, -ry), (rx - c, -ry), (rx, -ry + c), (rx, ry - c),
           (rx - c, ry), (-rx + c, ry), (-rx, ry - c), (-rx, -ry + c)]
    out = []
    for px, py in pts:
        x, y = cx + px, cy + py
        out.append((x, y, zf(x, y) if zf else z))
    return out


def ngon(z, cx, cy, r, n=6, ry=None, rot=0.0):
    """Regular n-gon ring (CCW seen from +Z); a flat side faces -Y when rot=0 and n is even."""
    ry = r if ry is None else ry
    out = []
    for i in range(n):
        a = rot - math.pi / 2 + math.pi / n + 2 * math.pi * i / n
        out.append((cx + r * math.cos(a), cy + ry * math.sin(a), z))
    return out


class Builder:
    """Accumulates all parts into one bmesh with hard bone weights and material indices."""

    def __init__(self):
        self.bm = bmesh.new()
        self.deform = self.bm.verts.layers.deform.verify()
        self.groups = {name: i for i, name in enumerate(BONE_NAMES)}
        self.mats = list(COLORS.keys())

    def _vert(self, co, bone):
        v = self.bm.verts.new(co)
        v[self.deform][self.groups[bone]] = 1.0
        return v

    def loft(self, rings, bones, mat, cap_bottom=True, cap_top=True):
        """rings: list of vertex rings (bottom to top); bones: one bone per ring or a single name."""
        if isinstance(bones, str):
            bones = [bones] * len(rings)
        vrings = [[self._vert(co, b) for co in ring] for ring, b in zip(rings, bones)]
        faces = []
        n = len(rings[0])
        for a, b in zip(vrings, vrings[1:]):
            for i in range(n):
                j = (i + 1) % n
                faces.append(self.bm.faces.new((a[i], a[j], b[j], b[i])))
        if cap_bottom:
            faces.append(self.bm.faces.new(list(reversed(vrings[0]))))
        if cap_top:
            faces.append(self.bm.faces.new(vrings[-1]))
        mi = self.mats.index(mat)
        for f in faces:
            f.material_index = mi
        bmesh.ops.recalc_face_normals(self.bm, faces=faces)
        return faces

    def box(self, cx, cy, z0, z1, rx, ry, bone, mat):
        lo = [(cx - rx, cy - ry, z0), (cx + rx, cy - ry, z0), (cx + rx, cy + ry, z0), (cx - rx, cy + ry, z0)]
        hi = [(x, y, z1) for x, y, _ in lo]
        return self.loft([lo, hi], bone, mat)

    def front_quad(self, x0, x1, z0, z1, y, bones, mat, z0r=None, z1r=None):
        """Flat quad facing -Y. Optional z0r/z1r give the right-hand bottom/top z (slanted)."""
        z0r = z0 if z0r is None else z0r
        z1r = z1 if z1r is None else z1r
        cos = [(x0, y, z0), (x1, y, z0r), (x1, y, z1r), (x0, y, z1)]
        return self.front_poly(cos, bones, mat)

    def front_poly(self, cos, bones, mat):
        """Polygon given CCW as seen from the front (-Y). bones: one per vertex or a single name."""
        if isinstance(bones, str):
            bones = [bones] * len(cos)
        f = self.bm.faces.new([self._vert(co, b) for co, b in zip(cos, bones)])
        f.material_index = self.mats.index(mat)
        f.normal_update()
        if f.normal.y > 0:
            f.normal_flip()
        return f


def torso_rings():
    # (z, cy, rx, ry, bone)
    spec = [
        (0.86, 0.000, 0.195, 0.125, "Hips"),   # jacket hem
        (0.98, -0.005, 0.190, 0.130, "Hips"),
        (1.08, -0.035, 0.210, 0.160, "Spine"),  # belly
        (1.18, -0.032, 0.208, 0.158, "Spine"),
        (1.30, -0.012, 0.215, 0.135, "Chest"),
        (1.42, 0.000, 0.266, 0.120, "Chest"),   # shoulder line
        (1.475, 0.000, 0.175, 0.100, "Chest"),
        (1.505, 0.000, 0.090, 0.075, "Chest"),
    ]
    return spec


def torso_front_y(z):
    """Y of the torso's flat front face at height z (linear between rings)."""
    spec = torso_rings()
    for (za, cya, _, rya, _), (zb, cyb, _, ryb, _) in zip(spec, spec[1:]):
        if za <= z <= zb:
            t = (z - za) / (zb - za)
            return (cya - rya) * (1 - t) + (cyb - ryb) * t
    raise ValueError(z)


def torso_bone(z):
    return "Hips" if z < 1.03 else ("Spine" if z < 1.24 else "Chest")


def build_body(b):
    # --- torso (jacket), continuous loft, per-ring bones -------------------------------------
    spec = torso_rings()
    b.loft([crect(z, 0, cy, rx, ry, 0.4) for z, cy, rx, ry, _ in spec], [s[4] for s in spec], "Suit")

    # --- shirt V, tie ------------------------------------------------------------------------
    def fy(z, off):
        return torso_front_y(z) - off

    vz = [(1.47, 0.060), (1.42, 0.050), (1.30, 0.028)]  # (z, half width) of the open V
    for (za, wa), (zb, wb) in zip(vz[1:], vz):  # lower ring first
        cos = [(-wa, fy(za, .004), za), (wa, fy(za, .004), za), (wb, fy(zb, .004), zb), (-wb, fy(zb, .004), zb)]
        b.front_poly(cos, [torso_bone(c[2]) for c in cos], "Shirt")
    cos = [(0, fy(1.20, .004), 1.20), (0.028, fy(1.30, .004), 1.30), (-0.028, fy(1.30, .004), 1.30)]
    b.front_poly(cos, [torso_bone(c[2]) for c in cos], "Shirt")
    # tie knot + blade
    b.front_quad(-0.017, 0.017, 1.412, 1.448, fy(1.43, .008), "Chest", "Tie")
    blade = [(1.412, 0.011), (1.33, 0.019), (1.25, 0.025)]
    for (za, wa), (zb, wb) in zip(blade[1:], blade):
        cos = [(-wa, fy(za, .007), za), (wa, fy(za, .007), za), (wb, fy(zb, .007), zb), (-wb, fy(zb, .007), zb)]
        b.front_poly(cos, [torso_bone(c[2]) for c in cos], "Tie")
    cos = [(0, fy(1.222, .007), 1.222), (0.025, fy(1.25, .007), 1.25), (-0.025, fy(1.25, .007), 1.25)]
    b.front_poly(cos, [torso_bone(c[2]) for c in cos], "Tie")
    # single jacket button below the V (slightly lighter than the suit would be nicer; keep dark)
    b.front_quad(-0.008, 0.008, 1.135, 1.151, torso_front_y(1.14) - 0.003, "Spine", "Feature")

    # --- collar + neck ----------------------------------------------------------------------
    b.loft([ngon(1.465, 0, 0.0, 0.080, 8), ngon(1.535, 0, 0.0, 0.071, 8)], "Chest", "Shirt")
    b.loft([ngon(1.47, 0, 0.005, 0.060, 6), ngon(1.61, 0, 0.012, 0.056, 6)], "Neck", "Skin")

    for side, sx in (("L", 1.0), ("R", -1.0)):
        build_leg(b, side, sx)
        build_arm(b, side, sx)


def build_leg(b, side, sx):
    x = LEG_X * sx
    ul, ll, ft = f"UpperLeg_{side}", f"LowerLeg_{side}", f"Foot_{side}"
    rings = [ngon(0.95, x, 0, 0.090), ngon(0.70, x, 0, 0.078), ngon(0.50, x, -0.004, 0.066),
             ngon(0.30, x, 0, 0.060), ngon(0.10, x, 0, 0.052)]
    b.loft(rings, [ul, ul, ll, ll, ll], "Suit")
    # shoe: sole ring, welt ring, ankle ring
    shoe = [crect(0.0, x, -0.045, 0.055, 0.125, 0.5), crect(0.055, x, -0.045, 0.056, 0.126, 0.5),
            crect(0.115, x, 0.0, 0.048, 0.07, 0.4)]
    b.loft(shoe, ft, "Shoe")


def build_arm(b, side, sx):
    x = ARM_X * sx
    ua, la, hd = f"UpperArm_{side}", f"LowerArm_{side}", f"Hand_{side}"
    rings = [ngon(1.435, x, 0, 0.044), ngon(1.405, x, 0, 0.062), ngon(1.18, x, 0, 0.055),
             ngon(1.15, x, 0, 0.053), ngon(0.93, x, 0, 0.047), ngon(0.905, x, 0, 0.048)]
    b.loft(rings, [ua, ua, ua, la, la, la], "Suit")
    b.loft([ngon(0.88, x, 0, 0.042), ngon(0.915, x, 0, 0.042)], la, "Shirt")  # cuff
    # hand: thin in X (palm faces the body), wider in Y
    hand = [crect(0.895, x, 0, 0.023, 0.039, 0.4), crect(0.84, x, -0.004, 0.027, 0.048, 0.4),
            crect(0.772, x, -0.004, 0.019, 0.037, 0.5)]
    b.loft(list(reversed(hand)), hd, "Skin")
    b.box(x - 0.006 * sx, -0.045, 0.835, 0.875, 0.011, 0.011, hd, "Skin")  # thumb


def build_head(b):
    spec = [  # z, cy, rx, ry
        (1.565, -0.006, 0.072, 0.075),  # chin / jowls
        (1.600, 0.000, 0.092, 0.095),
        (1.660, 0.004, 0.100, 0.101),
        (1.720, 0.004, 0.100, 0.101),
        (1.775, 0.008, 0.090, 0.094),
        (1.800, 0.010, 0.060, 0.064),
    ]
    b.loft([crect(z, 0, cy, rx, ry, 0.35) for z, cy, rx, ry in spec], "Head", "Skin")

    # hair helmet: bottom ring tilted (high at the forehead, low at the nape)
    def hz(_x, y):
        return 1.695 - 0.80 * (y - 0.006)

    hair = [crect(0, 0, 0.006, 0.107, 0.110, 0.35, zf=hz),
            crect(1.788, 0, 0.009, 0.097, 0.102, 0.35),
            crect(1.818, 0, 0.011, 0.066, 0.070, 0.4)]
    b.loft(hair, "Head", "Hair")

    face_y = -0.097  # front plane of the head between z 1.66..1.72
    for sx in (1.0, -1.0):
        # eyes
        x0, x1 = sorted((0.022 * sx, 0.044 * sx))
        b.front_quad(x0, x1, 1.680, 1.693, face_y - 0.0025, "Head", "Feature")
        # brows: inner end lower -> stern look
        inner, outer = 0.016 * sx, 0.052 * sx
        if sx > 0:
            b.front_quad(inner, outer, 1.700, 1.709, face_y - 0.003, "Head", "Feature", z0r=1.707, z1r=1.716)
        else:
            b.front_quad(outer, inner, 1.707, 1.716, face_y - 0.003, "Head", "Feature", z0r=1.700, z1r=1.709)
        # ears
        b.box(0.102 * sx, 0.012, 1.632, 1.690, 0.012, 0.022, "Head", "Skin")
    # nose: tapered wedge
    b.loft([crect(1.632, 0, -0.103, 0.015, 0.012, 0.3), crect(1.685, 0, -0.096, 0.009, 0.006, 0.3)], "Head", "Skin")
    # moustache (head) and mouth (jaw bone, scaled open in Talk)
    b.box(0.0, -0.099, 1.619, 1.631, 0.030, 0.006, "Head", "Hair")
    b.front_quad(-0.021, 0.021, 1.609, 1.615, -0.0975, "Jaw", "Mouth")


def srgb_to_linear(c):
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def make_material(name, hexcol):
    rgb = [srgb_to_linear(int(hexcol[i:i + 2], 16) / 255.0) for i in (0, 2, 4)]
    mat = bpy.data.materials.new(name)
    mat.diffuse_color = (*rgb, 1.0)
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    bsdf.inputs["Base Color"].default_value = (*rgb, 1.0)
    bsdf.inputs["Roughness"].default_value = 1.0
    bsdf.inputs["Metallic"].default_value = 0.0
    return mat


def build_mesh():
    b = Builder()
    build_body(b)
    build_head(b)
    me = bpy.data.meshes.new("BossMesh")
    b.bm.to_mesh(me)
    b.bm.free()
    for name, hexcol in COLORS.items():
        me.materials.append(make_material(name, hexcol))
    for poly in me.polygons:
        poly.use_smooth = False
    obj = bpy.data.objects.new("BossMesh", me)
    for name in BONE_NAMES:
        obj.vertex_groups.new(name=name)
    bpy.context.scene.collection.objects.link(obj)
    return obj


def build_armature():
    arm = bpy.data.armatures.new("BossRig")
    obj = bpy.data.objects.new("BossRig", arm)
    bpy.context.scene.collection.objects.link(obj)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.mode_set(mode="EDIT")
    ebs = {}
    for name, head, tail, parent in BONES:
        eb = arm.edit_bones.new(name)
        eb.head, eb.tail = Vector(head), Vector(tail)
        eb.roll = 0.0
        if parent:
            eb.parent = ebs[parent]
            eb.use_connect = False
        ebs[name] = eb
    bpy.ops.object.mode_set(mode="OBJECT")
    return obj


# --------------------------------------------------------------------------------------------
# Animation: each pose function maps phase t in [0,1) to
#   {bone: {"rot": [(axis, degrees), ...], "loc": (x,y,z), "scale_z": s}}
# Rotations/offsets are given in armature (Blender world) axes relative to the rest pose and
# converted to bone-local pose channels. Axis conventions (character faces -Y):
#   +X rotation on a downward limb swings it BACK; on the spine/head it tilts FORWARD.
#   +Z rotation turns the character towards its left.
# --------------------------------------------------------------------------------------------
X, Y, Z = Vector((1, 0, 0)), Vector((0, 1, 0)), Vector((0, 0, 1))


def smoothstep(e0, e1, x):
    t = min(1.0, max(0.0, (x - e0) / (e1 - e0)))
    return t * t * (3 - 2 * t)


STRIDE_DEG = 18.5  # thigh swing amplitude; tuned so stance feet move at ~WALK_SPEED
WALK_SPEED = 1.05  # m/s ground speed at animation speed 1.0 (matches src/office/boss.gd walk_speed)


def leg_angles(t):
    """Thigh, knee, foot angles (deg, +X convention) for the LEFT leg at phase t.

    Stance (t < 0.5): the thigh sweeps linearly from front to back so the planted foot slides
    backwards at a near-constant speed (= ground speed, little foot skating). Swing (t >= 0.5):
    the thigh eases forward again while the knee flexes to lift the foot.
    """
    a = STRIDE_DEG
    if t < 0.5:
        u = t / 0.5
        thigh = -a + 2 * a * u
        knee = 4.0 + 2.0 * math.sin(math.pi * u)  # slight give mid-stance
        foot = -(thigh + knee)  # sole flat on the floor
    else:
        u = (t - 0.5) / 0.5
        thigh = a - 2 * a * smoothstep(0.0, 1.0, u)
        knee = 4.0 + 50.0 * math.sin(math.pi * min(1.0, u * 1.15)) ** 1.2
        foot = -(thigh + knee) * 0.75 + 14.0 * math.sin(math.pi * u) * (1.0 - u)  # toes trail
    return thigh, knee, foot


def leg_reach(thigh, knee):
    return THIGH_LEN * math.cos(math.radians(thigh)) + SHIN_LEN * math.cos(math.radians(thigh + knee))


def pose_walk(t):
    p = 2 * math.pi * t
    tl, kl, fl = leg_angles(t)
    tr, kr, fr = leg_angles((t + 0.5) % 1.0)
    drop = max(leg_reach(tl, kl), leg_reach(tr, kr)) - (THIGH_LEN + SHIN_LEN)  # keep a foot grounded
    pose = {
        "Hips": {"rot": [(Z, -5.0 * math.cos(p)), (Y, 1.5 * math.sin(p))], "loc": (0, 0, drop + 0.004)},
        "Spine": {"rot": [(X, 4.0)]},
        "Chest": {"rot": [(Z, 8.0 * math.cos(p)), (X, 1.0 * math.cos(2 * p))]},
        "Neck": {"rot": [(X, -2.0)]},
        "Head": {"rot": [(Z, -3.0 * math.cos(p)), (X, -1.5 * math.cos(2 * p))]},
        "UpperLeg_L": {"rot": [(X, tl)]}, "LowerLeg_L": {"rot": [(X, kl)]}, "Foot_L": {"rot": [(X, fl)]},
        "UpperLeg_R": {"rot": [(X, tr)]}, "LowerLeg_R": {"rot": [(X, kr)]}, "Foot_R": {"rot": [(X, fr)]},
    }
    for side, sgn in (("L", 1.0), ("R", -1.0)):
        swing = 17.0 * math.cos(p) * sgn  # opposite to the same-side leg
        pose[f"UpperArm_{side}"] = {"rot": [(X, swing), (Y, -4.0 * sgn)]}
        pose[f"LowerArm_{side}"] = {"rot": [(X, -14.0 - 10.0 * max(0.0, -math.cos(p) * sgn))]}
        pose[f"Hand_{side}"] = {"rot": [(X, -6.0)]}
    return pose


def pose_idle(t):
    p = 2 * math.pi * t
    br = math.sin(p)  # one slow breath per loop
    pose = {
        "Hips": {"rot": [(Y, 0.8 * math.sin(p))], "loc": (0, 0, -0.003 * (1 - br))},
        "Spine": {"rot": [(X, 1.0 - 0.8 * br)]},
        "Chest": {"rot": [(X, -1.2 * br)]},
        "Neck": {"rot": [(X, 0.6 * br)]},
        "Head": {"rot": [(Z, 4.0 * math.sin(p)), (X, 2.0 + 1.5 * math.sin(2 * p))]},
    }
    for side, sgn in (("L", 1.0), ("R", -1.0)):
        pose[f"Shoulder_{side}"] = {"loc": (0, 0, 0.006 * (br + 1) / 2)}
        pose[f"UpperArm_{side}"] = {"rot": [(Y, (-3.0 - 1.0 * br) * sgn), (X, 2.0)]}
        pose[f"LowerArm_{side}"] = {"rot": [(X, -10.0 - 2.0 * br)]}
        pose[f"Hand_{side}"] = {"rot": [(X, -5.0)]}
    return pose


def pose_talk(t):
    p = 2 * math.pi * t
    env = smoothstep(0.08, 0.26, t) * (1.0 - smoothstep(0.68, 0.92, t))  # right hand up, then down
    beat = math.sin(3 * p)
    talking = 1.0 - smoothstep(0.80, 0.90, t) + smoothstep(0.97, 1.0, t)
    mouth = 1.0 + 2.6 * max(0.0, math.sin(5 * p)) * talking
    pose = {
        "Hips": {"rot": [(Y, 0.6 * math.sin(p))]},
        "Spine": {"rot": [(X, 1.5), (Z, -3.0 * env)]},
        "Chest": {"rot": [(X, -0.8 * math.sin(p)), (Z, -3.0 * env)]},
        "Neck": {"rot": [(X, 1.0)]},
        "Head": {"rot": [(X, 2.0 + 4.5 * max(0.0, beat) - 1.0 * max(0.0, -beat)), (Z, 5.0 * math.sin(p))]},
        "Jaw": {"scale_z": mouth},
        # left arm relaxed, right arm gestures
        "Shoulder_L": {"loc": (0, 0, 0.003 * math.sin(p))},
        "UpperArm_L": {"rot": [(Y, -3.0), (X, 2.0)]},
        "LowerArm_L": {"rot": [(X, -10.0)]},
        "Hand_L": {"rot": [(X, -5.0)]},
        "UpperArm_R": {"rot": [(X, -32.0 * env), (Y, 3.0 + 6.0 * env)]},
        "LowerArm_R": {"rot": [(X, -10.0 - (68.0 + 12.0 * beat) * env), (Z, 30.0 * env)]},
        "Hand_R": {"rot": [(X, -5.0 + 10.0 * env), (Y, 35.0 * env)]},
    }
    return pose


ANIMS = [("Walk", 30, pose_walk), ("Idle", 60, pose_idle), ("Talk", 45, pose_talk)]


def to_local_quat(bone, axis_angles):
    q = Quaternion()
    for axis, deg in axis_angles:
        q = Quaternion(axis, math.radians(deg)) @ q
    rest = bone.matrix_local.to_quaternion()
    return rest.inverted() @ q @ rest


def bake_action(arm_obj, name, frames, pose_fn):
    act = bpy.data.actions.new(name)
    act.use_fake_user = True
    arm_obj.animation_data_create()
    arm_obj.animation_data.action = act
    pbones = arm_obj.pose.bones
    prev = {}
    for f in range(frames + 1):
        pose = pose_fn((f % frames) / frames)
        for pb in pbones:
            ch = pose.get(pb.name, {})
            pb.rotation_mode = "QUATERNION"
            q = to_local_quat(pb.bone, ch.get("rot", []))
            if pb.name in prev:
                q.make_compatible(prev[pb.name])
            prev[pb.name] = q.copy()
            pb.rotation_quaternion = q
            rest3 = pb.bone.matrix_local.to_3x3()
            pb.location = rest3.inverted() @ Vector(ch.get("loc", (0, 0, 0)))
            scale = [1.0, 1.0, 1.0]
            if "scale_z" in ch:  # local axis most aligned with world Z
                col = max(range(3), key=lambda i: abs(rest3.col[i].z))
                scale[col] = ch["scale_z"]
            pb.scale = scale
            for path in ("rotation_quaternion", "location", "scale"):
                pb.keyframe_insert(path, frame=f, group=pb.name)
    act.use_frame_range = True
    act.frame_start, act.frame_end = 0, frames
    act.use_cyclic = True
    ad = arm_obj.animation_data
    track = ad.nla_tracks.new()
    track.name = name
    track.strips.new(name, 0, act)
    track.mute = True
    ad.action = None
    return act


def reset_pose(arm_obj):
    for pb in arm_obj.pose.bones:
        pb.rotation_quaternion = Quaternion()
        pb.location = (0, 0, 0)
        pb.scale = (1, 1, 1)


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    out = DEFAULT_OUT
    if "--out" in argv:
        out = os.path.abspath(argv[argv.index("--out") + 1])

    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.render.fps = FPS
    scene.unit_settings.system = "METRIC"
    scene.unit_settings.scale_length = 1.0
    bpy.context.preferences.edit.keyframe_new_interpolation_type = "LINEAR"

    arm_obj = build_armature()
    mesh_obj = build_mesh()
    mesh_obj.parent = arm_obj
    mod = mesh_obj.modifiers.new("Armature", "ARMATURE")
    mod.object = arm_obj

    for name, frames, fn in ANIMS:
        bake_action(arm_obj, name, frames, fn)
    reset_pose(arm_obj)
    scene.frame_set(0)

    tris = sum(len(p.vertices) - 2 for p in mesh_obj.data.polygons)
    print(f"[model_boss] triangles={tris} verts={len(mesh_obj.data.vertices)} bones={len(BONES)}")

    os.makedirs(os.path.dirname(out), exist_ok=True)
    bpy.ops.export_scene.gltf(
        filepath=out,
        export_format="GLB",
        export_yup=True,
        export_apply=True,
        export_animations=True,
        export_animation_mode="ACTIONS",
        export_force_sampling=True,
        export_frame_range=False,
        export_skins=True,
        export_def_bones=False,
        export_reset_pose_bones=True,
        export_optimize_animation_size=False,
        export_materials="EXPORT",
        export_texcoords=False,
        export_normals=True,
    )
    print(f"[model_boss] exported {out}")


if __name__ == "__main__":
    main()
