#!/usr/bin/env python3
"""Packs the exercise drawings into the one file the apps ship.

  python3 pack.py PAGE borders.json catalog.go OUT

PAGE holds body.glb, body.json, motions.json and motions.bin (README.md says
where they come from), borders.json the traced front and back of the standing
figure (borders.cjs), catalog.go is reps' catalog.

The file: "AEG1", the index's packed length, the index, then the blocks the
index points at, every one raw deflate. Lengths are little-endian.
ExerciseGuide.swift and Figure.swift read it; change both sides together.
"""
import json
import re
import struct
import sys
import zlib
from pathlib import Path
import numpy as np

page, borders, catalog, out = map(Path, sys.argv[1:5])


def deflate(raw):
    c = zlib.compressobj(9, zlib.DEFLATED, -15)
    return c.compress(raw) + c.flush()


def glb(path):
    b = path.read_bytes()
    n = struct.unpack("<I", b[12:16])[0]
    return json.loads(b[20:20 + n]), b[28 + n:]


def accessor(doc, blob, i, kind, width):
    view = doc["bufferViews"][doc["accessors"][i]["bufferView"]]
    raw = np.frombuffer(blob, np.uint8, view["byteLength"], view["byteOffset"])
    size, stride = np.dtype(kind).itemsize * width, view.get("byteStride")
    if stride and stride != size:
        raw = raw.reshape(-1, stride)[:, :size].copy().reshape(-1)
    return raw.view(kind).reshape(-1, width)


def planes(a, count=2):
    """The bytes of every number apart, low ones first: they pack better."""
    a = np.asarray(a).astype(np.uint32).ravel()
    return b"".join(((a >> (8 * k)) & 255).astype(np.uint8).tobytes() for k in range(count))


def zigzag(x):
    """Signed 16-bit differences (wrapping) as unsigned numbers, small ones small."""
    x = ((x + 32768) & 65535) - 32768
    return ((x << 1) ^ (x >> 31)) & 65535


def figure():
    doc, blob = glb(page / "body.glb")
    at = lambda i, kind, width: accessor(doc, blob, i, kind, width)
    P, N, A, D = at(0, "<f4", 3), at(1, "i1", 3), at(2, "u1", 2)[:, 0], at(3, "<u2", 2)[:, 0]
    J, W, tri = at(4, "u1", 4), at(5, "u1", 4), at(6, "<u4", 1).reshape(-1, 3)
    assert (A[tri] == A[tri[:, :1]]).all(), "a triangle lies in two areas"
    low, step = P.min(0), 5e-5
    Q = np.round((P - low) / step).astype(np.int64)
    assert Q.max() < 65536
    _, first, same = np.unique(np.c_[Q, A, D // 16, J, W // 4], axis=0, return_index=True, return_inverse=True)
    tri = same.reshape(-1)[tri]
    tri = tri[(tri[:, 0] != tri[:, 1]) & (tri[:, 1] != tri[:, 2]) & (tri[:, 0] != tri[:, 2])]
    # vertices in the order the triangles first ask for them
    flat = tri.ravel()
    _, seen = np.unique(flat, return_index=True)
    order = flat[np.sort(seen)]
    place = np.empty(len(first), np.int64)
    place[order] = np.arange(len(order))
    flat, pick = place[flat], first[order]
    Q, N, A, D, J, W = Q[pick], N[pick], A[pick], D[pick], J[pick], W[pick]
    top = np.maximum.accumulate(np.r_[-1, flat[:-1]]) + 1  # the next vertex not used yet
    delta = lambda a: zigzag(np.diff(a.astype(np.int64), prepend=0))
    raw = b"".join([
        *[planes(delta(Q[:, k])) for k in range(3)], *[N[:, k].tobytes() for k in range(3)], A.tobytes(), planes(delta(D)),
        *[J[:, k].tobytes() for k in range(4)], *[W[:, k].tobytes() for k in range(3)], planes(top - flat, 3)])
    nodes = doc["nodes"]
    parent = {c: i for i, n in enumerate(nodes) for c in n.get("children", [])}
    joints = doc["skins"][0]["joints"]
    assert joints == list(range(len(joints))) and all("rotation" not in n and "scale" not in n for n in nodes)
    assert all(parent.get(i, -1) < i for i in joints)
    body = json.loads((page / "body.json").read_text())
    return raw, {
        "vertices": len(Q), "indices": len(flat), "low": [round(float(v), 6) for v in low], "step": step, "reach": .05,
        "joints": [nodes[i]["name"] for i in joints], "parents": [parent.get(i, -1) for i in joints],
        "rest": [[round(float(v), 6) for v in nodes[i].get("translation", [0, 0, 0])] for i in joints],
        "areas": body["areas"], "left": body["left"], "blocks": body["blocks"], "whole": body["whole"]}


def move(lift, data):
    """One lift's rows, a number a column: second differences, packed."""
    w = len(lift["joints"]) * 4 + 3 + lift["tracks"] * 7 + lift["points"] * 3
    a = data[lift["at"] // 2:][:w * lift["n"]].reshape(lift["n"], w).astype(np.int64)
    for _ in range(2):
        a = np.diff(a, axis=0, prepend=np.zeros((1, w), np.int64))
    return planes(zigzag(a).T)


def drawing(view):
    """A traced side in ten-thousandths of its height, from the top left."""
    k = 10000 / view["m"]
    return {"width": round(view["n"] * k), "curves": [
        {"l": c["l"], "r": c["r"], "a": c["a"], "b": c["b"], "loop": c["loop"], "front": [v for s in c["front"] for v in s],
         "p": [round(v * k) for q in c["p"] for v in q]} for c in view["curves"]]}


key = lambda name: "".join(c for c in name.lower() if c.isalnum())


def table():
    text = re.search(r"const catalogTable = `\n(.*?)`", catalog.read_text(), re.S).group(1)
    return {f[0]: f for f in (line.split("|") for line in text.strip().split("\n"))}


def main():
    lifts, data = json.loads((page / "motions.json").read_text()), np.fromfile(page / "motions.bin", "<i2")
    names = table()
    missing = set(names) ^ {e["name"] for e in lifts}
    assert not missing, f"drawn and in the catalog differ: {missing}"
    blocks, size = [], 0

    def put(raw):
        nonlocal size
        b = deflate(raw)
        blocks.append(b)
        size += len(b)
        return [size - len(b), len(b), len(raw)]

    body, figure_index = figure()
    figure_index["block"] = put(body)
    sides = json.loads(borders.read_text())
    index = {"figure": figure_index, "front": drawing(sides[0]), "back": drawing(sides[1]), "lifts": []}
    for e in lifts:
        row = names[e["name"]]
        detail = {k: e[k] for k in ("joints", "still", "parts", "tracks", "points")}
        index["lifts"].append({
            "key": key(e["name"]), "name": e["name"], "equipment": row[1], "aliases": [a for a in row[8].split(",") if a],
            "main": e["main"], "also": e["also"], "turn": e["turn"], "tilt": e["tilt"], "size": e["size"], "mid": e["mid"],
            "secs": e["secs"], "frames": e["n"], "detail": put(json.dumps(detail, separators=(",", ":")).encode()), "rows": put(move(e, data))})
    head = deflate(json.dumps(index, separators=(",", ":")).encode())
    out.write_bytes(b"AEG1" + struct.pack("<I", len(head)) + head + b"".join(blocks))
    print(f"{out}: {out.stat().st_size:,} bytes, index {len(head):,}, figure {figure_index['block'][1]:,}, "
          f"{figure_index['vertices']:,} vertices, {len(lifts)} lifts")


main()
