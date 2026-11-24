"""Decode paired native Act 13 HUD draws against the original FORE allocations."""

from argparse import ArgumentParser
import json
from pathlib import Path
import struct

import numpy as np

from export_act13_host_geometry import decode_asset_mesh, digest, paired_clip_matrix, split_geometry
from export_act13_host_geometry import texture_state, vertex_constants_offset
from export_act13_host_textures import locate_pack, locate_texture
from fore_asset_probe import decode_file
from verify_act13_paired_draw_inputs import Draw, require

HEADER = struct.Struct("<21I6f")
VERTEX_SHADER = 0x090437658DDE7F91
PS_CONSTANTS = {
    0x485F10AE3F050514: [0, 4, 5, 10, 204, 255],
    0xD0B64BF6E55C9CDE: [0, 4, 5, 10, 176, 255],
    0xDA0D1321EB8A6776: [0, 4, 5, 10, 255],
}
DIGITS = (0x221D0, 0x22DD0, 0x239D0)


def read_draws(path, frame):
    raw = memoryview(path.read_bytes())
    cursor = 0
    expected = 1
    while cursor < len(raw):
        require(cursor + HEADER.size <= len(raw), "Incomplete native HUD draw header")
        values = HEADER.unpack_from(raw, cursor)
        magic, size, kind, ordinal, low_frame, high_frame, lo, hi, a, b, c, d = values[:12]
        require((magic, kind, ordinal, low_frame | high_frame << 32) ==
                (0x31444352, 1, expected, frame), "Native HUD draw belongs to a different frame or order")
        require(0 < size <= 131072, "Invalid native HUD draw size")
        cursor += HEADER.size
        require(cursor + size <= len(raw), "Incomplete native HUD draw payload")
        payload = raw[cursor:cursor + size]
        cursor += size
        expected += 1
        tl, br, blend, color, projected, x, y, width, height = values[12:21]
        require(projected and width and height, "Native HUD draw has no projected area")
        if (tl, br) not in ((0, 0x01700500), (0x01700000, 0x02D00500)):
            continue
        texture_marker = bytes(payload).find(b" complete=1 generations=")
        require(texture_marker >= 36, "Missing native HUD texture state")
        scissor = struct.unpack_from("<2i2I", payload, texture_marker - 36)
        draw = Draw(ordinal, (x, y, width, height), scissor, (a | b << 32, c | d << 32), values[21:], 0, payload)
        yield int(tl != 0), blend, color, lo | hi << 32, draw


def decode_frame(path, frame, pack, meta):
    draws = list(read_draws(path, frame))
    base, n, _ = locate_pack(pack, (item[-1] for item in draws))
    records = []
    for band, blend, color, submission, draw in draws:
        if draw.shaders[0] != VERTEX_SHADER or draw.shaders[1] not in PS_CONSTANTS:
            continue
        geometry = split_geometry(draw.payload, 20)
        if geometry is None:
            continue
        addr, vertices, index_bytes = geometry
        offset = addr - base
        if not (0 <= offset < len(pack) and pack[offset:offset + len(vertices)] == vertices):
            continue
        xyz, indices = decode_asset_mesh(vertices, index_bytes, 20)
        clip = paired_clip_matrix(draw, xyz, indices, 352 if band else 0)
        if clip is None:
            continue
        first = vertex_constants_offset(draw.payload)
        regs = PS_CONSTANTS[draw.shaders[1]]
        pixel = np.frombuffer(draw.payload, dtype="<f4", count=len(regs) * 4, offset=first + 9 * 16 + 32)
        fetch = texture_state(draw.payload)[0][0]
        tex_base = (fetch[1] & 0xfffff000) - base
        texture_record = locate_texture(meta, tex_base, fetch)
        if texture_record is None:
            continue
        depth = struct.unpack_from("<I", draw.payload, len(draw.payload) - 36)[0]
        row = dict(band=band, ordinal=draw.ordinal, blend=blend, color_control=color, depth=depth,
                   submission=submission, shader=f"{draw.shaders[1]:016X}", mesh=offset, bounds=draw.projected,
                   clip=clip[0], vertex_sha256=digest(vertices), index_sha256=digest(index_bytes),
                   vertex_bytes=len(vertices), indices=index_bytes.hex(),
                   world=np.frombuffer(draw.payload, dtype="<f4", count=16, offset=first + 64).reshape(4, 4).tolist(),
                   material={str(key): value.tolist() for key, value in zip(regs, pixel.reshape(-1, 4))},
                   texture=tex_base, fetch=fetch, texture_extent=list(texture_record))
        if draw.shaders[1] == 0xDA0D1321EB8A6776:
            for slot, digit_base in enumerate(DIGITS):
                distance = offset - digit_base
                if 0 <= distance <= 9 * 0x60 and distance % 0x60 == 0:
                    row["tool"] = slot
                    row["count"] = distance // 0x60
        records.append(row)
    return n, records


def main():
    args = ArgumentParser(description=__doc__)
    args.add_argument("title", type=Path)
    args.add_argument("captures", type=Path)
    args.add_argument("output", type=Path)
    args.add_argument("--ledgers", type=Path)
    args = args.parse_args()
    directory = args.ledgers or args.captures
    pack_file = args.title / "Resource/HardwareCrack/HardwareCrackSet.zig"
    pack = decode_file(pack_file, "xbox")
    meta = decode_file(pack_file.with_suffix(".zif"), "xbox")
    receipts = json.loads((args.captures / "route/native-compositions.json").read_text(encoding="utf-8-sig"))
    output = {}
    for receipt in receipts:
        frame, pid, request = (receipt[key] for key in ("frame", "pid", "request"))
        path = directory / f"hwc-hud-{pid}-{request}-{frame}.bin"
        require(path.is_file(), f"Missing same-frame HUD ledger {path.name}")
        anchors, rows = decode_frame(path, frame, pack, meta)
        counts = [(row["tool"], row["count"]) for row in rows if "tool" in row]
        require(len(counts) == 3 and sorted(slot for slot, _ in counts) == [0, 1, 2],
                "Expected exactly one original native digit per tool")
        output[receipt["pose"]] = dict(frame=frame, request=request, anchors=anchors, counts=counts, rows=rows,
                                       source_sha256=digest(path.read_bytes()))
    args.output.write_text(json.dumps(output, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
