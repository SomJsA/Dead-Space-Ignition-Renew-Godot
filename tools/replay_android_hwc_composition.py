"""Replay the captured Hardware Crack final compositor and compare its guest output."""

import argparse
import json
from pathlib import Path
import struct

import numpy as np
from PIL import Image


BYTE_ORDER = ([0, 1, 2, 3], [1, 0, 3, 2], [3, 2, 1, 0], [2, 3, 0, 1])


def untile(payload, offset, length, width, height, pitch, endian, tiled):
    data = np.frombuffer(payload, dtype=np.uint8, count=length, offset=offset).reshape(-1, 4)
    x, y = np.meshgrid(np.arange(width), np.arange(height))
    if tiled:
        macro = ((x >> 5) + (y >> 5) * (pitch >> 5)) << 9
        micro = ((x & 7) + ((y & 14) << 2)) << 2
        o = macro + ((micro & ~15) << 1) + (micro & 15) + ((y & 1) << 4)
        byte = ((o & ~511) << 3) + ((y & 16) << 7) + ((o & 448) << 2)
        byte += (((((y & 8) >> 2) + (x >> 3)) & 3) << 6) + (o & 63)
        indices = byte >> 2
    else:
        indices = x + y * pitch
    return data[indices][..., BYTE_ORDER[endian]]


def f32(word):
    return struct.unpack("<f", struct.pack("<I", word))[0]


def parse(path, *, write_metadata=True):
    raw = path.read_bytes()
    header_length, = struct.unpack_from("<I", raw)
    header = raw[4:4 + header_length].decode("ascii")
    payload = memoryview(raw)[4 + header_length:]
    records = [line.split() for line in header.splitlines()]
    if records[0][:2] != ["HWC-COMPOSITION", "1"]:
        raise ValueError("unexpected composition capture format")
    fetch = {}
    constants = {}
    registers = {}
    slots = {}
    images = {}
    output_width, output_height, output_pitch = 1280, 720, 1280
    for kind, *fields in records[1:]:
        if kind == "fetch":
            fetch[int(fields[0])] = [int(word, 16) for word in fields[1:]]
        elif kind == "constant":
            constants[int(fields[0])] = np.array([f32(int(word, 16)) for word in fields[1:]],
                                                  dtype=np.float32)
        elif kind == "register":
            registers[int(fields[0], 16)] = int(fields[1], 16)
        elif kind == "half_pixel_offset":
            registers["half_pixel_offset"] = fields[0] == "true"
        elif kind == "renderer":
            registers["renderer"] = fields[0]
        elif kind == "output_size":
            output_width, output_height, output_pitch = map(int, fields)
            if (output_width, output_height, output_pitch) != (900, 720, 928):
                raise ValueError("unrecognized partial-width composition target")
        elif kind == "slot":
            slot, address, off, size, width, height, pitch, fmt, endian, tiled, swizzle, signs = fields
            slots[int(slot)] = (int(address, 16), int(off), int(size), int(width), int(height),
                                int(pitch), int(fmt), int(endian), tiled in ("1", "true"),
                                int(swizzle, 16), int(signs))
        elif kind == "vertex":
            _, offset, length, endian = fields
            vertices = np.frombuffer(payload, dtype=np.uint8, count=int(length),
                                     offset=int(offset)).reshape(-1, 4)
            vertices = vertices[:, BYTE_ORDER[int(endian)]].copy().view("<f4").reshape(-1, 4)[:3]
        elif kind == "output":
            _, offset, length, info = fields
            info = int(info, 16)
            reference = untile(payload, int(offset), int(length), output_width, output_height,
                               output_pitch, info & 7, True)
            if (info >> 24) & 1:
                reference = reference[..., [2, 1, 0, 3]]
    for index, (_, offset, length, width, height, pitch, fmt, endian, tiled, swizzle, signs) in slots.items():
        if fmt not in (6, 14, 50) or signs != 0:
            raise ValueError(f"unsupported texture encoding for slot {index}: {fmt}, signs {signs}")
        rgb = untile(payload, offset, length, width, height, pitch, endian, tiled)
        channel = [(swizzle >> (3 * c)) & 7 for c in range(4)]
        images[index] = np.stack([
            rgb[..., c] if c < 4 else np.full((height, width), 0 if c == 4 else 255, dtype=np.uint8)
            for c in channel
        ], axis=-1)
    if write_metadata:
        path.with_suffix(".metadata.txt").write_text(header, encoding="ascii")
    return vertices, registers, fetch, constants, images, reference


def texture_sample(image, fetch, uv, half_texel=0.0):
    words = fetch
    height, width, _ = image.shape
    clamp_modes = [(words[0] >> shift) & 7 for shift in (10, 13)]
    filters = [(words[3] >> shift) & 3 for shift in (19, 21)]
    if len(set(filters)) != 1 or filters[0] not in (0, 1):
        raise ValueError(f"different or unsupported base filters {filters}")
    linear = filters[0] == 1
    pixel = uv * np.array([width, height], dtype=np.float32) + half_texel
    if linear:
        pixel -= 0.5
    floor = np.floor(pixel)
    base = floor.astype(np.int32)
    weight = pixel - floor

    def axis(index, extent, mode):
        if mode == 0:
            return index % extent, True
        if mode == 1:
            wrapped = index % (2 * extent)
            return np.minimum(wrapped, 2 * extent - 1 - wrapped), True
        if mode in (2, 4):
            return index.clip(0, extent - 1), True
        if mode == 6:
            return index.clip(0, extent - 1), (index >= 0) & (index < extent)
        raise ValueError(f"unsupported clamp mode {mode}")

    def read(dx, dy):
        ix, in_x = axis(base[..., 0] + dx, width, clamp_modes[0])
        iy, in_y = axis(base[..., 1] + dy, height, clamp_modes[1])
        rgba = image[iy, ix].astype(np.float32) / 255.0
        if isinstance(in_x & in_y, np.ndarray):
            if words[5] & 3:
                raise ValueError("non-black border color")
            rgba *= (in_x & in_y)[..., None]
        return rgba

    p00 = read(0, 0)
    if not linear:
        return p00
    wx, wy = weight[..., 0, None], weight[..., 1, None]
    top = p00 + (read(1, 0) - p00) * wx
    p01 = read(0, 1)
    bottom = p01 + (read(1, 1) - p01) * wx
    return top + (bottom - top) * wy


def texture_coordinate_affine(inputs):
    vertices, regs, _, _, _, reference = inputs
    flags = regs[0x2206]
    scales = [f32(regs[reg]) if flags & (1 << bit) else 1.0
              for reg, bit in ((0x210F, 0), (0x2111, 2))]
    offsets = [f32(regs[reg]) if flags & (1 << bit) else 0.0
               for reg, bit in ((0x2110, 1), (0x2112, 3))]
    positions = vertices[:, :2] * scales + offsets
    return np.linalg.solve(np.column_stack([positions, np.ones(3)]), vertices[:, 2:]).astype(np.float32)


def output_uvs(inputs, correction):
    affine = texture_coordinate_affine(inputs)
    reference = inputs[-1]
    height, width, _ = reference.shape
    x = np.arange(width, dtype=np.float32)[None, :, None] + 0.5 - correction
    y = np.arange(height, dtype=np.float32)[:, None, None] + 0.5 - correction
    return x * affine[0] + y * affine[1] + affine[2]


def compose_flat(images, fetch, uv):
    board = texture_sample(images[0], fetch[0], uv)
    glow = sum(texture_sample(images[index], fetch[index], uv, 0.5)[..., :3]
               for index in (4, 3, 2))
    board[..., :3] += glow
    return np.rint(board.clip(0, 1) * 255).astype(np.uint8)


def pixel_center_correction(regs):
    return 0.5 if regs["half_pixel_offset"] and not regs[0x2302] & 1 else 0.0


def replay(inputs, correction, flat=False):
    _, _, fetch, c, images, reference = inputs
    height, width, _ = reference.shape
    uv = output_uvs(inputs, correction)

    def sample(index, coordinates=uv, half_texel=0.0):
        return texture_sample(images[index], fetch[index], coordinates, half_texel)

    if flat:
        # This path also requires zero distortion alpha across the full input image.
        return compose_flat(images, fetch, uv), {}

    distortion = sample(1)
    displacement = (distortion[..., :2] * c[254][2] + c[254][0]) * distortion[..., 2:3]
    displaced = uv + displacement
    board = sample(0)
    mask = sample(1, displaced)[..., 3:4] ** 2
    board += (sample(0, displaced) - board) * mask
    glow = sum(sample(index, half_texel=0.5)[..., :3] * c[index - 2][:3]
               for index in (4, 3, 2))
    luma = c[255][[1, 2, 0]]
    gray = np.sum(glow * luma, axis=-1, keepdims=True)
    glow = (glow - gray) * c[5][0] + gray
    rgb = (glow * 2 + board[..., :3] * c[254][1]) * c[3][:3] + c[4][:3]
    gray = np.sum(rgb * luma, axis=-1, keepdims=True)
    rgb = ((rgb - gray) * c[5][1] + gray) * c[255][3]
    rgba = np.concatenate((rgb, board[..., 3:4]), axis=-1)
    pixels = np.rint(rgba.clip(0, 1) * 255).astype(np.uint8)
    active = mask[..., 0] != 0
    metrics = {
        "distortion_weight_nonzero_pct": round(float(active.mean()) * 100, 4),
        "max_weighted_displacement_px": (
            [round(float(value), 4) for value in
             np.max(np.abs(displacement[active]), axis=0) * [width, height]] if active.any()
            else [0.0, 0.0]
        ),
    }
    return pixels, metrics


def can_use_flat_composition(inputs):
    _, _, fetch, c, images, _ = inputs
    # Match the observed alpha swizzle and unsigned sampling with no border alpha.
    alpha_plane = images[1][..., 3]
    if np.any(alpha_plane) or (fetch[1][5] & 3) != 0:
        return False
    return (all(np.array_equal(c[index][:3], [1, 1, 1]) for index in (0, 1, 2, 3)) and
            np.array_equal(c[4][:3], [0, 0, 0]) and np.array_equal(c[5][:2], [1, 1]) and
            c[254][1] == 2 and c[255][3] == 0.5)


def replay_board_only(inputs, correction):
    """Sample the original board without distortion or glow, keeping the original tone."""
    _, _, fetch, constants, images, _ = inputs
    uv = output_uvs(inputs, correction)
    board = texture_sample(images[0], fetch[0], uv)
    rgb = board[..., :3] * constants[254][1] * constants[3][:3] + constants[4][:3]
    gray = np.sum(rgb * constants[255][[1, 2, 0]], axis=-1, keepdims=True)
    rgb = ((rgb - gray) * constants[5][1] + gray) * constants[255][3]
    rgba = np.concatenate((rgb, board[..., 3:4]), axis=-1)
    return np.rint(rgba.clip(0, 1) * 255).astype(np.uint8)


def difference(a, b):
    delta = np.abs(a.astype(np.int16) - b.astype(np.int16))
    worst = delta.max(axis=-1)
    changed_rows, changed_columns = np.nonzero(worst > 16)
    bounds = None
    if changed_rows.size:
        bounds = [int(changed_columns.min()), int(changed_rows.min()),
                  int(changed_columns.max()) + 1, int(changed_rows.max()) + 1]
    return {"mean_channel_delta": round(float(delta.mean()), 4),
            "max_channel_delta": int(delta.max()),
            "exact_pixels_pct": round(float((worst == 0).mean()) * 100, 4),
            "within_2_pixels_pct": round(float((worst <= 2).mean()) * 100, 4),
            "over_16_pixels_pct": round(float((worst > 16).mean()) * 100, 4),
            "over_16_bounds": bounds}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("captures", nargs="+", type=Path)
    parser.add_argument("--board-only", action="store_true",
                        help="Write an offline visual preview using only the original board input")
    args = parser.parse_args()
    results = {}
    decoded = []
    for path in args.captures:
        inputs = parse(path)
        decoded.append(inputs)
        reference = inputs[-1]
        Image.fromarray(reference).save(path.with_suffix(".guest.png"))
        regs = inputs[1]
        correction = pixel_center_correction(regs)
        host_output, sampling = replay(inputs, correction)
        Image.fromarray(host_output).save(path.with_suffix(".host.png"))
        results[path.stem] = {
            "pixel_center_correction": correction, **difference(host_output, reference), **sampling,
        }
        if "renderer" in regs:
            results[path.stem]["captured_renderer"] = regs["renderer"]
        if args.board_only:
            board_only = replay_board_only(inputs, correction)
            Image.fromarray(board_only).save(path.with_suffix(".board-only.png"))
            results[path.stem]["board_only_vs_capture"] = difference(board_only, reference)
        if can_use_flat_composition(inputs):
            flat_output, _ = replay(inputs, correction, flat=True)
            results[path.stem]["flat_vs_guest"] = difference(flat_output, reference)
            results[path.stem]["flat_vs_full"] = difference(flat_output, host_output)
    if len(decoded) == 2:
        results["between_captures"] = {
            f"slot_{i}": difference(decoded[0][-2][i], decoded[1][-2][i]) for i in range(5)
        } | {"output": difference(decoded[0][-1], decoded[1][-1])}
    print(json.dumps(results, indent=2))


if __name__ == "__main__":
    main()
