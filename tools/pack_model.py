#!/usr/bin/env python3
"""Package a .glb (plus auto-converted .usdz when Blender is available) into a Domikia 3D Model Pack (.zip)."""

import argparse
import json
import math
import os
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
import zipfile

BLENDER_USDZ_SCRIPT = """
import os
import sys
import tempfile
import bpy
from pxr import Sdf, UsdUtils

glb_path, usdz_path = sys.argv[-2], sys.argv[-1]
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=glb_path)
with tempfile.TemporaryDirectory() as tmpdir:
    tmp_usdc = os.path.join(tmpdir, "model.usdc")
    bpy.ops.wm.usd_export(
        filepath=tmp_usdc,
        export_materials=True,
        export_textures_mode="NEW",
        generate_preview_surface=True,
        convert_orientation=True,
        export_global_forward_selection="NEGATIVE_Z",
        export_global_up_selection="Y",
        evaluation_mode="RENDER",
        merge_parent_xform=False,
    )
    orig_cwd = os.getcwd()
    os.chdir(tmpdir)
    try:
        if not UsdUtils.CreateNewUsdzPackage(Sdf.AssetPath("model.usdc"), usdz_path):
            raise RuntimeError("UsdUtils.CreateNewUsdzPackage failed")
    finally:
        os.chdir(orig_cwd)
"""


def find_blender(explicit: str) -> str:
    if explicit:
        return explicit if Path(explicit).exists() else ""
    mac_app = "/Applications/Blender.app/Contents/MacOS/Blender"
    if Path(mac_app).exists():
        return mac_app
    return shutil.which("blender") or ""


def read_glb_bounds(glb_path: Path):
    data = glb_path.read_bytes()
    if len(data) < 20 or data[:4] != b"glTF":
        raise ValueError(f"not a valid binary glTF file: {glb_path}")
    json_len, chunk_type = struct.unpack_from("<I4s", data, 12)
    if chunk_type != b"JSON":
        raise ValueError("unexpected first glb chunk")
    gltf = json.loads(data[20 : 20 + json_len].decode("utf-8"))

    min_v = [1e9, 1e9, 1e9]
    max_v = [-1e9, -1e9, -1e9]
    found = False
    pos_accessors = set()
    for mesh in gltf.get("meshes", []):
        for prim in mesh.get("primitives", []):
            acc = prim.get("attributes", {}).get("POSITION")
            if isinstance(acc, int):
                pos_accessors.add(acc)
    accessors = gltf.get("accessors", [])
    for idx in pos_accessors:
        if 0 <= idx < len(accessors):
            a = accessors[idx]
            lo, hi = a.get("min"), a.get("max")
            if isinstance(lo, list) and isinstance(hi, list) and len(lo) == 3 and len(hi) == 3:
                found = True
                for i in range(3):
                    min_v[i] = min(min_v[i], float(lo[i]))
                    max_v[i] = max(max_v[i], float(hi[i]))
    if not found:
        return 4.8, 1.9, 1.5, 0.6
    sx = max(0.2, round(max_v[0] - min_v[0], 3))
    sy = max(0.2, round(max_v[1] - min_v[1], 3))
    sz = max(0.2, round(max_v[2] - min_v[2], 3))
    target_y = round(min_v[1] + sy * 0.42, 3)
    return sz, sx, sy, target_y


def convert_glb_to_usdz(blender_bin: str, glb_path: Path, usdz_path: Path) -> bool:
    with tempfile.TemporaryDirectory() as tmp:
        script_path = Path(tmp) / "convert_usdz.py"
        script_path.write_text(BLENDER_USDZ_SCRIPT, encoding="utf-8")
        env = dict(os.environ)
        env["HOME"] = tmp
        proc = subprocess.run(
            [blender_bin, "--background", "--python", str(script_path), "--", str(glb_path), str(usdz_path)],
            env=env,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            timeout=120,
        )
        if proc.returncode != 0 or not usdz_path.exists():
            print(f"WARN: Blender USDZ export failed (code={proc.returncode}):\n{proc.stdout[-800:]}")
            return False
        return True


def main():
    ap = argparse.ArgumentParser(description="Package a Domikia cross-platform 3D Model Pack (.zip)")
    ap.add_argument("--glb", required=True, help="Source .glb model path")
    ap.add_argument("--usdz", default="", help="Optional pre-converted .usdz path")
    ap.add_argument("--id", required=True, help="Pack ID (lowercase a-z0-9._-)")
    ap.add_argument("--name", required=True, help="Display name")
    ap.add_argument("--version", default="1.0.0")
    ap.add_argument("--category", default="mobility", choices=["mobility", "space", "energy", "generic"])
    ap.add_argument("--author", required=True, help="Explicit model author / attribution")
    ap.add_argument("--license", required=True, help="Explicit SPDX or asset license identifier (e.g. CC0-1.0, CC-BY-4.0)")
    ap.add_argument("--blender", default="", help="Optional Blender binary path for .glb -> .usdz conversion")
    ap.add_argument("--out", required=True, help="Output .zip pack path")
    args = ap.parse_args()

    author = args.author.strip()
    asset_license = args.license.strip()
    if not author or not asset_license:
        raise SystemExit("Error: --author and --license must be non-empty.")

    glb_path = Path(args.glb).resolve()
    if not glb_path.exists():
        raise SystemExit(f"missing .glb: {glb_path}")

    length_m, width_m, height_m, target_y = read_glb_bounds(glb_path)
    max_span = max(length_m, width_m, height_m)
    hero_dist = round(max(2.0, min(20.0, max_span * 1.18)), 2)
    top_dist = round(max(2.5, min(24.0, max_span * 1.45)), 2)

    with tempfile.TemporaryDirectory() as tmp:
        tmp_dir = Path(tmp)
        usdz_file = None
        if args.usdz:
            src_usdz = Path(args.usdz).resolve()
            if src_usdz.exists():
                usdz_file = src_usdz
        else:
            blender_bin = find_blender(args.blender)
            if blender_bin:
                candidate = tmp_dir / "model.usdz"
                if convert_glb_to_usdz(blender_bin, glb_path, candidate):
                    usdz_file = candidate

        formats = {"glb": "model.glb"}
        if usdz_file is not None:
            formats["usdz"] = "model.usdz"

        manifest = {
            "schemaVersion": 1,
            "id": args.id,
            "name": args.name,
            "version": args.version,
            "category": args.category,
            "author": author,
            "license": asset_license,
            "formats": formats,
            "camera": {
                "heroYawDeg": 38.0,
                "heroPitchDeg": 16.0,
                "heroDistM": hero_dist,
                "topYawDeg": 0.0,
                "topPitchDeg": 82.0,
                "topDistM": top_dist,
                "targetYM": target_y,
            },
            "bounds": {
                "lengthM": length_m,
                "widthM": width_m,
                "heightM": height_m,
            },
            "stage": {
                "autoFloor": True,
                "autoSentryRing": True,
                "autoContactShadow": True,
            },
            "parts": {
                "body_paint": "BodyPaint",
                "charge_port": "ChargePortFlap",
                "sentry_ring": "DomikiaSentryRing",
                "contact_shadow": "DomikiaContactShadow",
            },
        }

        out_path = Path(args.out).resolve()
        out_path.parent.mkdir(parents=True, exist_ok=True)
        with zipfile.ZipFile(out_path, "w", compression=zipfile.ZIP_DEFLATED) as zf:
            zf.writestr("model.json", json.dumps(manifest, indent=2, ensure_ascii=False))
            zf.write(glb_path, arcname="model.glb")
            if usdz_file is not None:
                zf.write(usdz_file, arcname="model.usdz")

        print(f"Packaged {out_path} (formats={list(formats.keys())}, bounds={length_m}x{width_m}x{height_m}m)")


if __name__ == "__main__":
    main()
