"""Import Hardware Crack particles and textures from an original D3D12 draw capture."""

from argparse import ArgumentParser
from collections import Counter
from hashlib import sha256
import json
from pathlib import Path
import struct

import numpy as np

from export_act13_host_textures import export_square_bc_chain
from fore_asset_probe import decode_file


HEADER = struct.Struct('<27I')
FETCH = struct.Struct('<6I')
CONSTANT_BYTES = 512 * 4 * 4
VIEWPORT = struct.Struct('<6f')
PARTICLE_SHADER = 0xE4188C6722825320
STRIDES = {0xA689ADD28038533F: 12, 0x248D1887BEC5DC20: 20}
BLENDS = {0x07060706: 'mix', 0x01060106: 'add'}
BLEND_CODES = {'mix': 0, 'add': 1}
DEFAULT_VIEWPORT = (640.0, 640.0, -360.0, 360.0, -1.0, 1.0)
INV_TAU = 1 / (2 * np.pi)
CORNER_CONSTANTS = {
    12: np.array([[-np.pi, 4, 1, 0], [-1, 0, .25, 2 * np.pi], [-3, -2, .5, INV_TAU]], dtype='f4'),
    20: np.array([[-np.pi, 1, INV_TAU, 0], [-1, 0, .25, 2 * np.pi], [-3, -2, .5, 4]], dtype='f4'),
}


def read_capture(capture, allow_truncated_tail):
    raw = memoryview(capture.read_bytes())
    cursor = 0
    frames = {}
    bindings = {}
    observed = Counter()
    previous = (0, 0)
    while cursor < len(raw):
        if len(raw) - cursor < HEADER.size:
            break
        (magic, frame, submission, vs_low, vs_high, ps_low, ps_high, primitive, count, mask,
         _, vertex_bytes, endian, slot, _, index_size, index_bytes, _, first, tl, br, offset,
         blend, depth, color, _, _) = HEADER.unpack_from(raw, cursor)
        vertex_shader = vs_high << 32 | vs_low
        pixel_shader = ps_high << 32 | ps_low
        stride = STRIDES.get(vertex_shader)
        if (magic != 0x31545048 or pixel_shader != PARTICLE_SHADER or stride is None
                or (frame, submission) < previous or primitive != 13 or count == 0 or count % 4
                or mask != 1 or (endian, slot, first) != (2, 95, 0)
                or index_size or index_bytes or not count // 4 * stride <= vertex_bytes <= 1024 * 1024
                or (tl, br) not in ((0, 0x01700500), (0x01700000, 0x02D00500))
                or blend not in BLENDS or depth != 0x708763 or color != 15):
            raise ValueError(f'Unsupported particle draw at byte {cursor}')
        next_record = cursor + HEADER.size + FETCH.size + VIEWPORT.size + CONSTANT_BYTES + vertex_bytes
        if next_record > len(raw):
            break
        fetch = FETCH.unpack_from(raw, cursor + HEADER.size)
        viewport = VIEWPORT.unpack_from(raw, cursor + HEADER.size + FETCH.size)
        if viewport != DEFAULT_VIEWPORT or offset != (0x7EA00000 if tl else 0):
            raise ValueError(f'Unsupported particle viewport at frame {frame}')
        constants_at = cursor + HEADER.size + FETCH.size + VIEWPORT.size
        constants = np.frombuffer(raw, '<f4', CONSTANT_BYTES // 4, constants_at).reshape(512, 4)
        if (not np.isfinite(constants[8:19]).all()
                or not np.array_equal(constants[253:256], CORNER_CONSTANTS[stride])
                or not np.all(constants[256] == 1)):
            raise ValueError(f'Unexpected particle shader inputs at frame {frame}')
        particle_count = count // 4
        vertex_at = constants_at + CONSTANT_BYTES
        positions = np.ndarray((particle_count, 3), '>f2', raw, vertex_at, (stride, 2))
        if not np.isfinite(positions).all():
            raise ValueError(f'Non-finite particle positions at frame {frame}')
        address = fetch[1] & ~0xfff
        if bindings.setdefault(address, fetch) != fetch:
            raise ValueError(f'Texture state changed at guest address {address:08X}')
        observed[address, vertex_shader, blend] += 1
        vertices = raw[vertex_at:vertex_at + particle_count * stride].tobytes()
        frames.setdefault(frame, ([], []))[int(tl != 0)].append(
            (address, vertex_shader, blend, constants[8:19].tobytes(), vertices))
        previous = frame, submission
        cursor = next_record
    trailing = len(raw) - cursor
    if not frames or (trailing and not allow_truncated_tail):
        raise ValueError('Expected a valid capture with complete particle draw records')
    return frames, bindings, observed, trailing


def instance_buffer(vertex_shader, constants, vertices):
    """Decode native 8-in-32 vertex fetches into the Godot MultiMesh layout."""
    stride = STRIDES[vertex_shader]
    count = len(vertices) // stride
    xyz = np.ndarray((count, 3), '>f2', vertices, 0, (stride, 2)).astype(np.float32)
    argb = np.ndarray((count, 4), 'u1', vertices, 8, (stride, 1))
    if stride == 12:
        sizes = np.broadcast_to(constants[8, :2], (count, 2))
        angle = np.full(count, constants[8, 2], dtype=np.float32)
    else:
        sizes = np.ndarray((count, 2), '>f2', vertices, 16, (stride, 2)).astype(np.float32)
        angle = np.ndarray(count, '>f4', vertices, 12, (stride,)).astype(np.float32)
    if not np.isfinite(sizes).all() or not np.isfinite(angle).all():
        raise ValueError('Non-finite particle extents or angle')
    # Native scalar trigonometry wraps the angle into [-pi, pi) first.
    phase = angle * np.float32(INV_TAU) + np.float32(0.5)
    angle = (phase - np.floor(phase)) * np.float32(2 * np.pi) - np.float32(np.pi)
    buffer = np.zeros((count, 20), dtype='<f4')
    buffer[:, [0, 5, 10]] = 1
    buffer[:, [3, 7, 11]] = xyz
    buffer[:, 12:16] = argb[:, [1, 2, 3, 0]] / 255.0
    buffer[:, 16:18] = sizes * 0.5
    buffer[:, 18] = np.sin(angle)
    buffer[:, 19] = np.cos(angle)
    return buffer


def replay_stream(frames, texture_offsets):
    records = []
    omitted = []
    last = max(frames)
    for frame, (upper, lower) in sorted(frames.items()):
        if upper != lower:
            if frame != last or upper[:len(lower)] != lower:
                raise ValueError(f'Particle strips do not match at frame {frame}')
            omitted.append(frame)
            continue
        camera = upper[0][3][:128]
        if len(upper) > 64 or any(draw[3][:128] != camera for draw in upper):
            raise ValueError(f'Unsupported particle batch or camera layout at frame {frame}')
        packet = bytearray(struct.pack('<I', len(upper)) + camera)
        for address, vertex_shader, blend, state, vertices in upper:
            constants = np.frombuffer(state, '<f4').reshape(11, 4)
            instances = instance_buffer(vertex_shader, constants, vertices)
            packet.extend(struct.pack('<IIIff', texture_offsets[address], BLEND_CODES[BLENDS[blend]],
                                      len(instances), *constants[10, :2]))
            packet.extend(instances.tobytes())
        records.append(struct.pack('<II', frame, len(packet)) + packet)
    if not records:
        raise ValueError('No complete paired particle frames')
    return b'HPR1' + struct.pack('<I', len(records)) + b''.join(records), omitted


def texture_key(data):
    value = 14695981039346656037
    for byte in data:
        value = ((value ^ byte) * 1099511628211) & 0xFFFFFFFFFFFFFFFF
    return f'{value:016x}'


def export(title, capture, dumps, output, allow_truncated_tail=False):
    title = title.resolve(strict=True)
    output = output.resolve()
    if output.is_relative_to(title) or output.exists():
        raise ValueError('Choose a fresh output directory outside the original title')
    frames, bindings, observed, trailing = read_capture(capture, allow_truncated_tail)
    pack_path = title / 'Resource/HardwareCrack/HardwareCrackSet.zig'
    metadata_path = pack_path.with_suffix('.zif')
    pack = decode_file(pack_path, 'xbox')
    metadata = decode_file(metadata_path, 'xbox')
    textures = []
    assets = {}
    texture_offsets = {}
    for address, fetch in sorted(bindings.items()):
        candidates = list(dumps.glob(f'xenos_{address:08X}_*.bin'))
        if len(candidates) != 1:
            raise ValueError(f'Expected one native texture dump for {address:08X}')
        data = candidates[0].read_bytes()
        width, height = (fetch[2] & 8191) + 1, ((fetch[2] >> 13) & 8191) + 1
        if fetch[1] & 63 != 20 or len(data) != width * height:
            raise ValueError(f'Native BC3 base level is incomplete at {address:08X}')
        offset = pack.find(data)
        if offset < 0 or pack.find(data, offset + 1) >= 0 or offset % 4096:
            raise ValueError(f'Native texture does not uniquely match the local FORE pack at {address:08X}')
        dds, hashes = export_square_bc_chain(pack, metadata, offset, fetch)
        name = f'particle-{offset:08x}.dds'
        assets[name] = dds
        texture_offsets[address] = offset
        draws = [
            {'vertex_shader': f'{vertex_shader:016X}', 'stride': STRIDES[vertex_shader],
             'blend': BLENDS[blend], 'draws': count}
            for (binding, vertex_shader, blend), count in sorted(observed.items())
            if binding == address
        ]
        textures.append({
            'file': name, 'fore_offset': offset, 'size': [width, height],
            'mips': len(hashes) - 1, 'guest_texture_sha256': sha256(data).hexdigest(),
            'guest_texture_key': texture_key(data), 'dds_sha256': sha256(dds).hexdigest(), 'draws': draws,
        })
    if len({row['guest_texture_key'] for row in textures}) != len(textures):
        raise ValueError('Particle texture keys are ambiguous')
    replay, omitted = replay_stream(frames, texture_offsets)
    replay_file = 'particle-replay.bin'
    manifest = {
        'schema': 1, 'pixel_shader': f'{PARTICLE_SHADER:016X}',
        'capture_sha256': sha256(capture.read_bytes()).hexdigest(),
        'pack_sha256': sha256(pack_path.read_bytes()).hexdigest(),
        'metadata_sha256': sha256(metadata_path.read_bytes()).hexdigest(),
        'draws': sum(observed.values()), 'frames': sorted(frames), 'trailing_capture_bytes': trailing,
        'textures': textures,
        'replay': {'file': replay_file, 'sha256': sha256(replay).hexdigest(),
                   'frames': len(frames) - len(omitted), 'omitted_frames': omitted},
    }
    output.mkdir(parents=True, exist_ok=False)
    for name, data in assets.items():
        (output / name).write_bytes(data)
    (output / replay_file).write_bytes(replay)
    (output / 'particle-textures.json').write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8')
    return manifest


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    for name in ('title', 'capture', 'dumps', 'output'):
        parser.add_argument(name, type=Path)
    parser.add_argument('--allow-truncated-tail', action='store_true',
                        help='Use complete records from a capture interrupted during its final write')
    args = parser.parse_args()
    result = export(args.title, args.capture, args.dumps, args.output, args.allow_truncated_tail)
    print(json.dumps({key: result[key] for key in ('draws', 'trailing_capture_bytes')}
                     | {'frames': len(result['frames']), 'textures': len(result['textures'])}))
