"""Export verified Hardware Crack geometry from a local Xbox FORE installation.

The retired draw ledger supplies provenance and stream bounds. Every emitted
index and position is read from the local resource pack after byte comparison.
The GLB is a geometry library for host-engine calibration.
"""

from argparse import ArgumentParser
from collections import Counter
from hashlib import sha256
import json
from pathlib import Path
import runpy
import struct

import numpy as np

from fore_asset_probe import decode_file


VERTEX_STRIDES = {
    0x090437658DDE7F91: 20, 0x9A67C55A42E9936D: 20,
    0x3C9F894587FBE5EB: 20, 0x4F3AC7531E789B0A: 20,
    0x0098C512876ECECD: 24, 0x8C330D0E5A1A4E7D: 24,
    0x5A0221CF9CEC23AF: 28,
}
DRAW_FOOTER_BYTES = 52
VERTEX_FETCH = struct.Struct('<4I')
INDEX_CONTRACT = struct.Struct('<3I')
GLB_HEADER = struct.Struct('<4sII')
GLB_CHUNK = struct.Struct('<I4s')
BASE_UV_SHADER = 0x0098C512876ECECD


def digest(data):
    return sha256(data).hexdigest()


def split_geometry(payload, stride):
    if len(payload) <= DRAW_FOOTER_BYTES + VERTEX_FETCH.size + stride * 3:
        return None
    tail = len(payload) - DRAW_FOOTER_BYTES
    # VkIndexType UINT16, Xenos k8in16, Xenos triangle list.
    if INDEX_CONTRACT.unpack_from(payload, tail) != (0, 1, 4):
        return None
    matches = []
    # The state section includes a variable-length texture-generation string.
    # Both stream lengths and the footer stay four-byte aligned from the end.
    for offset in range(len(payload) % 4, tail - VERTEX_FETCH.size, 4):
        address, descriptor, vertex_bytes, index_bytes = VERTEX_FETCH.unpack_from(payload, offset)
        if (address & 3 != 3 or descriptor & 3 != 2
                or vertex_bytes != ((descriptor >> 2) & 0xFFFFFF) * 4
                or vertex_bytes < stride * 3 or vertex_bytes % stride
                or index_bytes < 6 or index_bytes % 6):
            continue
        start = offset + VERTEX_FETCH.size
        split = start + vertex_bytes
        if split + index_bytes == tail:
            matches.append((address & ~3, payload[start:split], payload[split:tail]))
    return matches[0] if len(matches) == 1 else None

def texture_state(payload):
    marker = b' complete=1 generations='
    start = payload.find(marker)
    if start < 4 or payload.find(marker, start + len(marker)) >= 0:
        return None
    cursor = start + struct.unpack_from('<I', payload, start - 4)[0]
    if not start + len(marker) <= cursor <= len(payload) - 4:
        return None
    mask = struct.unpack_from('<I', payload, cursor)[0]
    cursor += 4
    fetches = {}
    for slot in range(32):
        if mask & (1 << slot):
            if cursor > len(payload) - 24:
                return None
            fetches[slot] = struct.unpack_from('<6I', payload, cursor)
            cursor += 24
    return fetches, cursor


def vertex_constants_offset(payload):
    state = texture_state(payload)
    if state is None:
        return None
    _, cursor = state
    # Both sampler tables follow the fetch descriptors and precede c0..c3.
    for _ in range(2):
        if cursor > len(payload) - 4:
            return None
        sampler_count = struct.unpack_from('<I', payload, cursor)[0]
        if sampler_count > 32:
            return None
        cursor += 4 + 4 * sampler_count
    return cursor


def original_clip_matrix(payload, xyz, indices, projected, scissor):
    cursor = vertex_constants_offset(payload)
    if cursor is None or cursor > len(payload) - 64 or projected is None:
        return None
    matrix = np.frombuffer(payload, dtype='<f4', count=16, offset=cursor).reshape(4, 4)
    if not np.isfinite(matrix).all():
        return None
    positions = xyz[np.unique(indices)]
    clip = np.column_stack((positions, np.ones(len(positions), dtype=np.float32))) @ matrix
    if not np.isfinite(clip).all() or (clip[:, 3] <= 0.01).any():
        return None
    # Act 13 upper band uses the original 1280x720 viewport, then a 368-row scissor.
    xy = (clip[:, :2] / clip[:, 3, None] * [1, -1] + 1) * [640, 360]
    left, top, width, height = projected
    low = xy.min(axis=0)
    high = xy.max(axis=0)
    sx, sy, sw, sh = scissor
    visible_low = np.maximum(low, [sx, sy])
    visible_high = np.minimum(high, [sx + sw, sy + sh])
    if not np.all(visible_low <= visible_high):
        return None
    # Require the independently archived vertex projection's guard rectangle.
    error = float(max(np.abs(visible_low - [left, top]).max(),
                      np.abs(visible_high - [left + width, top + height]).max()))
    if error > 3.1:
        return None
    return matrix.tolist(), error


def decode_asset_mesh(vertex_stream, index_stream, stride):
    # Positions are the first three Xenos k8in32 float words in these shaders.
    xyz = np.ndarray((len(vertex_stream) // stride, 3), dtype='>f4',
                     buffer=vertex_stream, strides=(stride, 4)).astype('<f4')
    indices = np.frombuffer(index_stream, dtype='>u2').astype('<u2')
    if not np.isfinite(xyz).all() or int(indices.max()) >= len(xyz):
        raise ValueError('Invalid original object-space position or index range')
    return xyz, indices


def decode_base_uv(draw, vertex_stream):
    if draw.shaders[0] != BASE_UV_SHADER:
        return None
    constants = vertex_constants_offset(draw.payload)
    if constants is None or constants + 12 * 16 > len(draw.payload):
        return None
    # This shader loads FMT_16_16_FLOAT at word 5, exports o2.xy and
    # subtracts the low half from c255.x. c255 follows c0 through c10.
    offset = struct.unpack_from('<f', draw.payload, constants + 11 * 16)[0]
    stride = VERTEX_STRIDES[BASE_UV_SHADER]
    uv = np.ndarray((len(vertex_stream) // stride, 2), dtype='>f2',
                    buffer=vertex_stream, offset=20, strides=(stride, 2)).astype('<f4')
    uv[:, 1] = offset - uv[:, 1]
    return uv if np.isfinite(uv).all() else None


def glb_bytes(meshes):
    document = {'asset': {'version': '2.0', 'generator': 'HLEIG verified FORE geometry'},
                'scene': 0, 'scenes': [{'nodes': []}], 'nodes': [], 'meshes': [],
                'accessors': [], 'bufferViews': [], 'buffers': []}
    blob = bytearray()

    def add_accessor(data, component, shape, target, bounds=None):
        blob.extend(b'\0' * (-len(blob) % 4))
        view = len(document['bufferViews'])
        raw = data.tobytes()
        document['bufferViews'].append({'buffer': 0, 'byteOffset': len(blob), 'byteLength': len(raw),
                                        'target': target})
        blob.extend(raw)
        accessor = {'bufferView': view, 'componentType': component, 'count': len(data), 'type': shape}
        if bounds is not None:
            accessor.update(min=bounds[0], max=bounds[1])
        index = len(document['accessors'])
        document['accessors'].append(accessor)
        return index

    for row, xyz, indices, uv in meshes:
        primitive = {'attributes': {'POSITION': add_accessor(xyz, 5126, 'VEC3', 34962, row['bounds_xyz'])},
                     'indices': add_accessor(indices, 5123, 'SCALAR', 34963), 'mode': 4}
        if uv is not None:
            primitive['attributes']['TEXCOORD_0'] = add_accessor(uv, 5126, 'VEC2', 34962)
        document['meshes'].append({'name': row['mesh'], 'primitives': [primitive]})
        index = len(document['nodes'])
        document['nodes'].append({'name': row['mesh'], 'mesh': index})
        document['scenes'][0]['nodes'].append(index)

    blob.extend(b'\0' * (-len(blob) % 4))
    document['buffers'].append({'byteLength': len(blob)})
    metadata = json.dumps(document, separators=(',', ':')).encode()
    metadata += b' ' * (-len(metadata) % 4)
    size = GLB_HEADER.size + 2 * GLB_CHUNK.size + len(metadata) + len(blob)
    return (GLB_HEADER.pack(b'glTF', 2, size) + GLB_CHUNK.pack(len(metadata), b'JSON') + metadata
            + GLB_CHUNK.pack(len(blob), b'BIN\0') + blob)


def export(title_root, evidence, output, loader):
    title_root = title_root.resolve(strict=True)
    output = output.resolve()
    if output.is_relative_to(title_root) or output.exists():
        raise ValueError("Use a fresh output directory outside the original game")
    pack = title_root / 'Resource/HardwareCrack/HardwareCrackSet.zig'
    metadata_pack = pack.with_suffix('.zif')
    if not decode_file(metadata_pack, 'xbox').startswith(b'FORE'):
        raise ValueError('Expected an original Xbox FORE manifest')
    source = decode_file(pack, 'xbox')
    report = loader['load'](evidence / 'prefix-capture-report.json')
    reference = report['captures'][0]
    draws = loader['load_draws'](evidence, reference)
    unique = {}
    instances = []
    counts = Counter()
    for draw in draws:
        stride = VERTEX_STRIDES.get(draw.shaders[0])
        geometry = split_geometry(draw.payload, stride) if stride else None
        if geometry is None:
            counts['unsupported_geometry'] += 1
            continue
        _, vertices, indices = geometry
        vertex_offset, index_offset = source.find(vertices), source.find(indices)
        if vertex_offset < 0 or index_offset < 0:
            counts['source_pack_unmatched'] += 1
            continue
        local_vertices = memoryview(source)[vertex_offset:vertex_offset + len(vertices)]
        xyz, index_array = decode_asset_mesh(
            local_vertices,
            memoryview(source)[index_offset:index_offset + len(indices)], stride)
        uv = decode_base_uv(draw, local_vertices)
        uv_hash = digest(uv.tobytes()) if uv is not None else None
        counts['matched_draws'] += 1
        key = vertex_offset, index_offset, len(vertices), len(indices), stride, uv_hash
        name = f'fore_{vertex_offset:08x}_{index_offset:08x}_{len(indices):x}'
        if uv_hash is not None:
            name += f'_uv_{uv_hash[:12]}'
            counts['original_uv_draws'] += 1
        projection = original_clip_matrix(draw.payload, xyz, index_array, draw.projected, draw.scissor)
        if projection is not None:
            matrix, error = projection
            instances.append({'mesh': name, 'draw_ordinal': draw.ordinal,
                              'clip_columns': matrix, 'projected_xywh': draw.projected,
                              'scissor_xywh': draw.scissor,
                              'distance_to_guard_edge_px': round(error, 4)})
        if key in unique:
            unique[key][0]['draw_ordinals'].append(draw.ordinal)
            continue
        row = {'mesh': name,
               'pack_vertex_offset': vertex_offset, 'pack_index_offset': index_offset,
               'vertex_sha256': digest(vertices), 'index_sha256': digest(indices),
               'position_le_sha256': digest(xyz.tobytes()),
               'triangle_index_le32_sha256': digest(index_array.astype('<i4').tobytes()),
               'vertex_stride': stride, 'vertices': len(xyz), 'triangles': len(index_array) // 3,
               'bounds_xyz': [xyz.min(axis=0).tolist(), xyz.max(axis=0).tolist()],
               'draw_ordinals': [draw.ordinal]}
        if uv_hash is not None:
            row['uv_le_sha256'] = uv_hash
        unique[key] = row, xyz, index_array, uv
    if not unique:
        raise ValueError('No original mesh matched the retired draw ledger')
    output.mkdir(parents=True)
    model = glb_bytes(unique.values())
    (output / 'act13-original-geometry.glb').write_bytes(model)
    receipt = {'pack_sha256': digest(pack.read_bytes()), 'metadata_sha256': digest(metadata_pack.read_bytes()),
               'mesh_library_sha256': digest(model),
               'pid': reference['pid'], 'frame': reference['frame'], 'submission': reference['submission'],
               'total_draws': len(draws), 'coverage': counts, 'mesh_count': len(unique),
               'meshes': [entry[0] for entry in unique.values()], 'instances': instances,
               'scope': 'Original positions, indices, selected UVs and verified clip transforms from one upper-band draw segment.'}
    (output / 'geometry-manifest.json').write_text(json.dumps(receipt, indent=2) + '\n', encoding='utf-8')
    return receipt


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('title_root', type=Path)
    parser.add_argument('evidence', type=Path)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    root = Path(__file__).resolve().parent.parent
    verifier = root / 'out/performance-reset-20261121/android-board-segment2-tile-inputs-v2/verify-tile-coverage.py'
    result = export(args.title_root, args.evidence, args.output, runpy.run_path(str(verifier)))
    print(json.dumps({k: v for k, v in result.items() if k not in ('meshes', 'instances')}, indent=2))
