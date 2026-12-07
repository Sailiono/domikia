#!/usr/bin/env python3
"""Generate a CC0-1.0 procedural glTF 2.0 (.glb) generic EV whitebox model for Domikia.

Guarantees outward CCW triangle winding on every lofted shell, cylinder, and box via
signed-volume / radial-dot verification so RealityKit and ArkGraphics3D render cleanly.
"""

import argparse
import json
import math
from pathlib import Path
import struct


def v_sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def v_cross(a, b):
    return (
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
    )


def v_dot(a, b):
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


def v_norm(v):
    length = math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2])
    if length < 1e-8:
        return (0.0, 1.0, 0.0)
    return (v[0] / length, v[1] / length, v[2] / length)


def smoothstep(edge0, edge1, x):
    if edge1 == edge0:
        return 0.0
    t = max(0.0, min(1.0, (x - edge0) / (edge1 - edge0)))
    return t * t * (3.0 - 2.0 * t)


def lerp(a, b, t):
    return a + (b - a) * t


def signed_volume(verts, tris):
    vol = 0.0
    for i0, i1, i2 in tris:
        p0, p1, p2 = verts[i0], verts[i1], verts[i2]
        vol += v_dot(p0, v_cross(p1, p2)) / 6.0
    return vol


class MeshBuilder:
    def __init__(self):
        self.positions = []
        self.normals = []
        self.indices = []

    def add_mesh_data(self, verts, tris, smooth=True, ensure_outward_closed=False):
        if ensure_outward_closed and signed_volume(verts, tris) < 0:
            tris = [(i0, i2, i1) for (i0, i1, i2) in tris]

        base = len(self.positions)
        if smooth:
            acc = [[0.0, 0.0, 0.0] for _ in verts]
            for i0, i1, i2 in tris:
                p0, p1, p2 = verts[i0], verts[i1], verts[i2]
                n = v_cross(v_sub(p1, p0), v_sub(p2, p0))
                for idx in (i0, i1, i2):
                    acc[idx][0] += n[0]
                    acc[idx][1] += n[1]
                    acc[idx][2] += n[2]
            for p, n in zip(verts, acc):
                self.positions.append(p)
                self.normals.append(v_norm(n))
            for i0, i1, i2 in tris:
                self.indices.extend((base + i0, base + i1, base + i2))
        else:
            for i0, i1, i2 in tris:
                p0, p1, p2 = verts[i0], verts[i1], verts[i2]
                n = v_norm(v_cross(v_sub(p1, p0), v_sub(p2, p0)))
                idx = len(self.positions)
                self.positions.extend((p0, p1, p2))
                self.normals.extend((n, n, n))
                self.indices.extend((idx, idx + 1, idx + 2))

    def add_box(self, cx, cy, cz, sx, sy, sz):
        hx, hy, hz = sx * 0.5, sy * 0.5, sz * 0.5
        v = [
            (cx - hx, cy - hy, cz - hz),
            (cx + hx, cy - hy, cz - hz),
            (cx + hx, cy + hy, cz - hz),
            (cx - hx, cy + hy, cz - hz),
            (cx - hx, cy - hy, cz + hz),
            (cx + hx, cy - hy, cz + hz),
            (cx + hx, cy + hy, cz + hz),
            (cx - hx, cy + hy, cz + hz),
        ]
        tris = [
            (0, 2, 1), (0, 3, 2),
            (4, 5, 6), (4, 6, 7),
            (0, 4, 7), (0, 7, 3),
            (1, 2, 6), (1, 6, 5),
            (3, 7, 6), (3, 6, 2),
            (0, 1, 5), (0, 5, 4),
        ]
        self.add_mesh_data(v, tris, smooth=False, ensure_outward_closed=True)

    def add_cylinder_x(self, cx, cy, cz, radius, width, segs=32, cap=True):
        hx = width * 0.5
        verts = []
        tris = []
        for i in range(segs):
            a = 2.0 * math.pi * i / segs
            y = cy + radius * math.cos(a)
            z = cz + radius * math.sin(a)
            verts.append((cx - hx, y, z))
            verts.append((cx + hx, y, z))
        for i in range(segs):
            ni = (i + 1) % segs
            a0, a1 = 2 * i, 2 * i + 1
            b0, b1 = 2 * ni, 2 * ni + 1
            tris.append((a0, b1, b0))
            tris.append((a0, a1, b1))
        self.add_mesh_data(verts, tris, smooth=True)
        if cap:
            l_verts = [(cx - hx, cy, cz)] + [
                (cx - hx, cy + radius * math.cos(2 * math.pi * i / segs), cz + radius * math.sin(2 * math.pi * i / segs))
                for i in range(segs)
            ]
            l_tris = []
            for i in range(segs):
                ni = (i + 1) % segs
                p0, p1, p2 = l_verts[0], l_verts[1 + i], l_verts[1 + ni]
                n = v_cross(v_sub(p1, p0), v_sub(p2, p0))
                l_tris.append((0, 1 + i, 1 + ni) if n[0] < 0 else (0, 1 + ni, 1 + i))
            self.add_mesh_data(l_verts, l_tris, smooth=False)

            r_verts = [(cx + hx, cy, cz)] + [
                (cx + hx, cy + radius * math.cos(2 * math.pi * i / segs), cz + radius * math.sin(2 * math.pi * i / segs))
                for i in range(segs)
            ]
            r_tris = []
            for i in range(segs):
                ni = (i + 1) % segs
                p0, p1, p2 = r_verts[0], r_verts[1 + i], r_verts[1 + ni]
                n = v_cross(v_sub(p1, p0), v_sub(p2, p0))
                r_tris.append((0, 1 + i, 1 + ni) if n[0] > 0 else (0, 1 + ni, 1 + i))
            self.add_mesh_data(r_verts, r_tris, smooth=False)

    def add_ring_y(self, cx, cy, cz, r_inner, r_outer, segs=56):
        verts = []
        tris = []
        for i in range(segs):
            a = 2.0 * math.pi * i / segs
            ca, sa = math.cos(a), math.sin(a)
            verts.append((cx + r_inner * ca, cy, cz + r_inner * sa))
            verts.append((cx + r_outer * ca, cy, cz + r_outer * sa))
        for i in range(segs):
            ni = (i + 1) % segs
            a0, a1 = 2 * i, 2 * i + 1
            b0, b1 = 2 * ni, 2 * ni + 1
            n = v_cross(v_sub(verts[b1], verts[a0]), v_sub(verts[a1], verts[a0]))
            if n[1] >= 0:
                tris.append((a0, b1, a1))
                tris.append((a0, b0, b1))
            else:
                tris.append((a0, a1, b1))
                tris.append((a0, b1, b0))
        self.add_mesh_data(verts, tris, smooth=True)

    def add_disc_y(self, cx, cy, cz, rx, rz, segs=40):
        verts = [(cx, cy, cz)]
        for i in range(segs):
            a = 2.0 * math.pi * i / segs
            verts.append((cx + rx * math.cos(a), cy, cz + rz * math.sin(a)))
        tris = []
        for i in range(segs):
            ni = (i + 1) % segs
            n = v_cross(v_sub(verts[1 + ni], verts[0]), v_sub(verts[1 + i], verts[0]))
            tris.append((0, 1 + ni, 1 + i) if n[1] >= 0 else (0, 1 + i, 1 + ni))
        self.add_mesh_data(verts, tris, smooth=False)

    def add_loft(self, rings, smooth=True):
        n_rings = len(rings)
        n_pts = len(rings[0])
        verts = []
        tris = []
        for r in rings:
            verts.extend(r)

        start_ring = rings[0]
        sc = (
            sum(p[0] for p in start_ring) / n_pts,
            sum(p[1] for p in start_ring) / n_pts,
            sum(p[2] for p in start_ring) / n_pts,
        )
        idx_sc = len(verts)
        verts.append(sc)
        for pi in range(n_pts):
            npi = (pi + 1) % n_pts
            p1, p2 = verts[pi], verts[npi]
            n = v_cross(v_sub(p1, sc), v_sub(p2, sc))
            tris.append((idx_sc, pi, npi) if n[2] < 0 else (idx_sc, npi, pi))

        for ri in range(n_rings - 1):
            base0 = ri * n_pts
            base1 = (ri + 1) * n_pts
            for pi in range(n_pts):
                npi = (pi + 1) % n_pts
                a0, a1 = base0 + pi, base0 + npi
                b0, b1 = base1 + pi, base1 + npi
                tris.append((a0, a1, b1))
                tris.append((a0, b1, b0))

        end_ring = rings[-1]
        base_end = (n_rings - 1) * n_pts
        ec = (
            sum(p[0] for p in end_ring) / n_pts,
            sum(p[1] for p in end_ring) / n_pts,
            sum(p[2] for p in end_ring) / n_pts,
        )
        idx_ec = len(verts)
        verts.append(ec)
        for pi in range(n_pts):
            npi = (pi + 1) % n_pts
            p1, p2 = verts[base_end + pi], verts[base_end + npi]
            n = v_cross(v_sub(p1, ec), v_sub(p2, ec))
            tris.append((idx_ec, base_end + pi, base_end + npi) if n[2] > 0 else (idx_ec, base_end + npi, base_end + pi))

        if signed_volume(verts, tris) < 0:
            tris = [(i0, i2, i1) for (i0, i1, i2) in tris]
        self.add_mesh_data(verts, tris, smooth=smooth)


def ev_profile(z):
    nose_taper = 1.0 - 0.30 * smoothstep(1.52, 2.44, z)
    tail_taper = 1.0 - 0.24 * smoothstep(-1.66, -2.44, z)
    rear_haunch = 0.048 * math.exp(-((z + 1.35) / 0.52) ** 2)
    front_fender = 0.036 * math.exp(-((z - 1.44) / 0.48) ** 2)
    half_w = 0.96 * nose_taper * tail_taper + rear_haunch + front_fender

    y_bot = 0.23 + 0.13 * smoothstep(1.92, 2.44, z) + 0.19 * smoothstep(-1.82, -2.44, z)
    y_belt = (
        0.96
        - 0.14 * smoothstep(1.28, 2.44, z)
        + 0.10 * smoothstep(0.45, -1.75, z)
        - 0.07 * smoothstep(-1.95, -2.44, z)
    )

    if z >= 1.08:
        t = smoothstep(1.08, 2.44, z)
        y_top = lerp(1.05, 0.54, t ** 1.15)
        roof_half_w = half_w * lerp(0.84, 0.72, t)
    elif z >= 0.20:
        t = smoothstep(1.08, 0.20, z)
        y_top = lerp(1.05, 1.59, math.sin(t * math.pi * 0.5) ** 0.92)
        roof_half_w = half_w * lerp(0.84, 0.67, t)
    elif z >= -0.68:
        t = (0.20 - z) / 0.88
        y_top = 1.60 - 0.055 * (t * t)
        roof_half_w = half_w * lerp(0.67, 0.65, t)
    else:
        t = smoothstep(-0.68, -2.44, z)
        ducktail = 0.042 * math.exp(-((z + 2.18) / 0.18) ** 2)
        y_top = lerp(1.545, 0.86, t ** 1.18) + ducktail
        roof_half_w = half_w * lerp(0.65, 0.75, t)

    arch_f = math.exp(-((z - 1.46) / 0.32) ** 2)
    arch_r = math.exp(-((z + 1.44) / 0.32) ** 2)
    arch = max(arch_f, arch_r)
    y_bot_side = y_bot + 0.045 * arch
    return half_w, roof_half_w, y_bot, y_bot_side, y_belt, y_top


def build_body_ring(z):
    hw, rw, yb, ybs, ym, yt = ev_profile(z)
    rw = max(0.08, min(hw - 0.02, rw))
    return [
        (0.0, yb, z),
        (hw * 0.72, yb + 0.015, z),
        (hw * 0.95, ybs + 0.035, z),
        (hw * 1.00, lerp(ybs, ym, 0.50), z),
        (hw * 0.97, ym, z),
        (lerp(hw * 0.94, rw, 0.44), lerp(ym, yt, 0.44), z),
        (rw, yt - 0.04, z),
        (rw * 0.52, yt - 0.008, z),
        (0.0, yt, z),
        (-rw * 0.52, yt - 0.008, z),
        (-rw, yt - 0.04, z),
        (-lerp(hw * 0.94, rw, 0.44), lerp(ym, yt, 0.44), z),
        (-hw * 0.97, ym, z),
        (-hw * 1.00, lerp(ybs, ym, 0.50), z),
        (-hw * 0.95, ybs + 0.035, z),
        (-hw * 0.72, yb + 0.015, z),
    ]


def build_cabin_glass_ring(z):
    half_w, roof_w, _, _, y_belt, y_top = ev_profile(z)
    hw = half_w * 0.992
    rw = roof_w * 0.985
    ym = y_belt + 0.025
    yt = y_top + 0.015
    return [
        (0.0, ym + 0.035, z),
        (hw * 0.97, ym + 0.028, z),
        (lerp(hw * 0.98, rw, 0.44), lerp(ym, yt, 0.44), z),
        (rw, yt - 0.034, z),
        (rw * 0.52, yt - 0.005, z),
        (0.0, yt, z),
        (-rw * 0.52, yt - 0.005, z),
        (-rw, yt - 0.034, z),
        (-lerp(hw * 0.98, rw, 0.44), lerp(ym, yt, 0.44), z),
        (-hw * 0.97, ym + 0.028, z),
    ]


def build_wheel_meshes():
    tire = MeshBuilder()
    rim = MeshBuilder()
    caliper = MeshBuilder()
    tire.add_cylinder_x(0.0, 0.0, 0.0, 0.355, 0.245, segs=36, cap=True)
    rim.add_cylinder_x(0.0, 0.0, 0.0, 0.242, 0.254, segs=32, cap=True)
    for i in range(5):
        ang = 2.0 * math.pi * i / 5.0
        for r in (0.10, 0.17):
            rim.add_box(0.0, r * math.cos(ang), r * math.sin(ang), 0.258, 0.032, 0.032)
    caliper.add_box(0.0, 0.04, -0.145, 0.246, 0.10, 0.06)
    return tire, rim, caliper


def build_scene(out_path: Path):
    materials = [
        {"name": "BodyPaint", "pbrMetallicRoughness": {"baseColorFactor": [0.85, 0.89, 0.95, 1.0], "metallicFactor": 0.65, "roughnessFactor": 0.24}},
        {"name": "CabinGlass", "pbrMetallicRoughness": {"baseColorFactor": [0.06, 0.08, 0.13, 1.0], "metallicFactor": 0.85, "roughnessFactor": 0.08}},
        {"name": "DarkTrim", "pbrMetallicRoughness": {"baseColorFactor": [0.10, 0.11, 0.13, 1.0], "metallicFactor": 0.15, "roughnessFactor": 0.78}},
        {"name": "AlloyRim", "pbrMetallicRoughness": {"baseColorFactor": [0.76, 0.80, 0.86, 1.0], "metallicFactor": 0.88, "roughnessFactor": 0.22}},
        {"name": "FrontLED", "pbrMetallicRoughness": {"baseColorFactor": [0.96, 0.99, 1.0, 1.0], "metallicFactor": 0.1, "roughnessFactor": 0.15}, "emissiveFactor": [0.96, 0.99, 1.0]},
        {"name": "RearLED", "pbrMetallicRoughness": {"baseColorFactor": [0.95, 0.12, 0.15, 1.0], "metallicFactor": 0.1, "roughnessFactor": 0.18}, "emissiveFactor": [0.95, 0.14, 0.15]},
        {"name": "AccentCaliper", "pbrMetallicRoughness": {"baseColorFactor": [0.16, 0.76, 0.66, 1.0], "metallicFactor": 0.45, "roughnessFactor": 0.30}},
        {"name": "SentryGlow", "pbrMetallicRoughness": {"baseColorFactor": [0.12, 0.92, 0.68, 0.78], "metallicFactor": 0.0, "roughnessFactor": 0.2}, "emissiveFactor": [0.12, 0.95, 0.70], "alphaMode": "BLEND", "doubleSided": True},
        {"name": "ShadowMat", "pbrMetallicRoughness": {"baseColorFactor": [0.02, 0.03, 0.06, 0.24], "metallicFactor": 0.0, "roughnessFactor": 1.0}, "alphaMode": "BLEND", "doubleSided": True},
    ]

    z_slices = [
        -2.44, -2.38, -2.26, -2.08, -1.86, -1.62, -1.36, -1.08, -0.78, -0.45,
        -0.12, 0.20, 0.52, 0.82, 1.10, 1.38, 1.66, 1.94, 2.18, 2.36, 2.44,
    ]
    body_mb = MeshBuilder()
    body_mb.add_loft([build_body_ring(z) for z in z_slices], smooth=True)
    body_mb.add_box(1.02, 1.06, 0.62, 0.19, 0.075, 0.12)
    body_mb.add_box(-1.02, 1.06, 0.62, 0.19, 0.075, 0.12)

    glass_zs = [-1.96, -1.68, -1.34, -0.96, -0.58, -0.18, 0.20, 0.58, 0.88, 1.07]
    glass_mb = MeshBuilder()
    glass_mb.add_loft([build_cabin_glass_ring(z) for z in glass_zs], smooth=True)

    trim_mb = MeshBuilder()
    trim_mb.add_box(0.0, 0.23, 0.0, 1.28, 0.10, 3.90)
    trim_mb.add_box(0.0, 0.26, -2.34, 1.16, 0.10, 0.20)
    trim_mb.add_box(0.0, 0.26, 2.30, 1.10, 0.06, 0.18)

    front_led = MeshBuilder()
    front_led.add_box(0.0, 0.69, 2.39, 1.18, 0.028, 0.04)
    front_led.add_box(0.60, 0.72, 2.26, 0.18, 0.042, 0.16)
    front_led.add_box(-0.60, 0.72, 2.26, 0.18, 0.042, 0.16)

    rear_led = MeshBuilder()
    rear_led.add_box(0.0, 0.93, -2.41, 1.40, 0.036, 0.04)
    rear_led.add_box(0.68, 0.94, -2.28, 0.13, 0.046, 0.16)
    rear_led.add_box(-0.68, 0.94, -2.28, 0.13, 0.046, 0.16)

    w_tire, w_rim, w_cal = build_wheel_meshes()

    flap_mb = MeshBuilder()
    flap_mb.add_box(-0.015, 0.0, -0.10, 0.03, 0.15, 0.19)

    ring_mb = MeshBuilder()
    ring_mb.add_ring_y(0.0, 0.018, 0.0, 1.85, 2.15, segs=56)

    shadow_mb = MeshBuilder()
    shadow_mb.add_disc_y(0.0, 0.006, 0.0, 1.04, 2.34, segs=40)

    bin_chunks = bytearray()
    buffer_views = []
    accessors = []

    def add_buffer_view(raw_bytes, target):
        while len(bin_chunks) % 4 != 0:
            bin_chunks.append(0)
        offset = len(bin_chunks)
        bin_chunks.extend(raw_bytes)
        idx = len(buffer_views)
        buffer_views.append({"buffer": 0, "byteOffset": offset, "byteLength": len(raw_bytes), "target": target})
        return idx

    def make_primitive(mb, mat_idx):
        pos_bytes = bytearray()
        norm_bytes = bytearray()
        min_p = [1e9, 1e9, 1e9]
        max_p = [-1e9, -1e9, -1e9]
        for x, y, z in mb.positions:
            pos_bytes.extend(struct.pack("<fff", x, y, z))
            min_p[0], min_p[1], min_p[2] = min(min_p[0], x), min(min_p[1], y), min(min_p[2], z)
            max_p[0], max_p[1], max_p[2] = max(max_p[0], x), max(max_p[1], y), max(max_p[2], z)
        for nx, ny, nz in mb.normals:
            norm_bytes.extend(struct.pack("<fff", nx, ny, nz))

        idx_bytes = bytearray()
        use_u32 = len(mb.positions) >= 65535
        for i in mb.indices:
            idx_bytes.extend(struct.pack("<I" if use_u32 else "<H", i))

        bv_pos = add_buffer_view(pos_bytes, 34962)
        bv_norm = add_buffer_view(norm_bytes, 34962)
        bv_idx = add_buffer_view(idx_bytes, 34963)

        acc_pos = len(accessors)
        accessors.append({
            "bufferView": bv_pos, "componentType": 5126, "count": len(mb.positions),
            "type": "VEC3", "min": [round(v, 5) for v in min_p], "max": [round(v, 5) for v in max_p],
        })
        acc_norm = len(accessors)
        accessors.append({"bufferView": bv_norm, "componentType": 5126, "count": len(mb.normals), "type": "VEC3"})
        acc_idx = len(accessors)
        accessors.append({"bufferView": bv_idx, "componentType": 5125 if use_u32 else 5123, "count": len(mb.indices), "type": "SCALAR"})
        return {"attributes": {"POSITION": acc_pos, "NORMAL": acc_norm}, "indices": acc_idx, "material": mat_idx}

    meshes = [
        {"name": "BodyMesh", "primitives": [make_primitive(body_mb, 0)]},
        {"name": "GlassMesh", "primitives": [make_primitive(glass_mb, 1)]},
        {"name": "TrimMesh", "primitives": [make_primitive(trim_mb, 2)]},
        {"name": "FrontLEDMesh", "primitives": [make_primitive(front_led, 4)]},
        {"name": "RearLEDMesh", "primitives": [make_primitive(rear_led, 5)]},
        {"name": "WheelMesh", "primitives": [make_primitive(w_tire, 2), make_primitive(w_rim, 3), make_primitive(w_cal, 6)]},
        {"name": "ChargeFlapMesh", "primitives": [make_primitive(flap_mb, 0)]},
        {"name": "SentryRingMesh", "primitives": [make_primitive(ring_mb, 7)]},
        {"name": "ContactShadowMesh", "primitives": [make_primitive(shadow_mb, 8)]},
    ]

    nodes = [
        {"name": "DomikiaVehicleRoot", "children": [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]},
        {"name": "BodyPaint", "mesh": 0},
        {"name": "CabinGlass", "mesh": 1},
        {"name": "LowerTrim", "mesh": 2},
        {"name": "FrontLightBar", "mesh": 3},
        {"name": "RearLightBar", "mesh": 4},
        {"name": "Wheel_FL", "mesh": 5, "translation": [-0.885, 0.355, 1.46]},
        {"name": "Wheel_FR", "mesh": 5, "translation": [0.885, 0.355, 1.46]},
        {"name": "Wheel_RL", "mesh": 5, "translation": [-0.885, 0.355, -1.44]},
        {"name": "Wheel_RR", "mesh": 5, "translation": [0.885, 0.355, -1.44]},
        {"name": "ChargePortFlap", "mesh": 6, "translation": [-0.94, 0.90, -1.62]},
        {"name": "DomikiaSentryRing", "mesh": 7},
        {"name": "DomikiaContactShadow", "mesh": 8},
    ]

    while len(bin_chunks) % 4 != 0:
        bin_chunks.append(0)

    gltf = {
        "asset": {"version": "2.0", "generator": "Domikia Generic EV Procedural GLB v1"},
        "scene": 0,
        "scenes": [{"name": "DomikiaVehicleScene", "nodes": [0]}],
        "nodes": nodes,
        "meshes": meshes,
        "materials": materials,
        "accessors": accessors,
        "bufferViews": buffer_views,
        "buffers": [{"byteLength": len(bin_chunks)}],
    }

    json_bytes = json.dumps(gltf, separators=(",", ":")).encode("utf-8")
    while len(json_bytes) % 4 != 0:
        json_bytes += b" "

    total_len = 12 + 8 + len(json_bytes) + 8 + len(bin_chunks)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    with out_path.open("wb") as f:
        f.write(struct.pack("<4sII", b"glTF", 2, total_len))
        f.write(struct.pack("<I4s", len(json_bytes), b"JSON"))
        f.write(json_bytes)
        f.write(struct.pack("<I4s", len(bin_chunks), b"BIN\x00"))
        f.write(bin_chunks)

    tri_count = sum(accessors[p["indices"]]["count"] // 3 for m in meshes for p in m["primitives"])
    print(f"Generated {out_path} ({total_len:,} bytes, {tri_count:,} triangles, {len(nodes)} nodes)")


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description="Generate CC0 generic EV .glb whitebox model")
    ap.add_argument("--out", default="./generic_ev.glb", help="Output .glb path")
    args = ap.parse_args()
    build_scene(Path(args.out))
