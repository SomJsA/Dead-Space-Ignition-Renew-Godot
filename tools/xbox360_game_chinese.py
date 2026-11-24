"""Stage Simplified Chinese TEXT and native Xenos font pages for the Xbox title."""

import argparse
import csv
from dataclasses import replace
import hashlib
import json
import os
from pathlib import Path
import shutil
import struct
import sys
import unicodedata
import zlib

from xbox360_stz_inventory import iter_chunks, read_text_records, single_chunk
from xbox360_stz_roundtrip import align, canonical_text_chunk, parse_resource
from xbox360_stz_text_write import build_text_chunk, plan_text_strings, validate_writable_container
from xenos_block_export import _column, _row
from translate_xbox360_preview import CONTROL, chinese_target, load_terms

DATA_MARKER = "hleig-zh-cn-v3"


def translated_tables(draft):
    terms = load_terms()
    tables = {}
    with draft.open(encoding="utf-8-sig", newline="") as stream:
        for row in csv.DictReader(stream, delimiter="\t"):
            name, kind, key = row["record_id"].split(":")
            if kind != "TEXT" or key in tables.get(name, {}):
                raise ValueError(f"Invalid or duplicate draft identity {row['record_id']}")
            text = row["en"]
            target = chinese_target(text, row["zh-CN"], terms)
            if CONTROL.findall(text) != CONTROL.findall(target):
                raise ValueError(f"Formatting markers changed at {row['record_id']}")
            tables.setdefault(name, {})[key] = (row["source_sha256"], target)
    return tables


def replacements_for(records, table):
    if table.keys() != {row["key"] for row in records}:
        raise ValueError("Source and draft TEXT keys differ")
    replacements = {}
    for row in records:
        source = row["source_text"].encode("utf-8")
        key = row["key"]
        digest, text = table[key]
        if hashlib.sha256(source).hexdigest() != digest or "\0" in text:
            raise ValueError(f"Invalid source hash or replacement at TEXT {key}")
        if text.encode("utf-8") != source:
            replacements[int(key, 16)] = text
    return replacements


def tile_bc2(linear, width, height):
    """Tile BC2 and swap bytes within each 16-bit lane of the title's texture format."""
    columns, rows = width // 4, height // 4
    tiled = bytearray(columns * align(rows, 32) * 16)
    for y in range(rows):
        row = _row(y, columns, 4)
        for x in range(columns):
            start = (y * columns + x) * 16
            block = linear[start:start + 16]
            target = _column(x, y, 4, row)
            tiled[target:target + 16:2] = block[1::2]
            tiled[target + 1:target + 16:2] = block[::2]
    return tiled


def extra_glyphs(texts):
    return {ord(ch) for text in texts for ch in text
            if 127 < ord(ch) < 65535 and unicodedata.category(ch) not in {"Co", "Cc", "Cf"}}


def translated_chunk(records, replacements):
    encoded = {key: value.encode("utf-8") for key, value in replacements.items()}
    planned = plan_text_strings(records, encoded)
    need = align(12 + 8 * len(records), 16) + sum(len(item.encoded_text) + 1 for item in planned)
    chunk, _ = build_text_chunk(records, encoded, align(16 + need, 64))
    return chunk


def encode_stz(parsed, ptex, relo, texture):
    opaque_tail = b""
    validation_input = parsed
    if not parsed.texture_raw_size:
        end = parsed.relocation_offset + parsed.relocation_stored_size
        opaque_tail = parsed.data[end:parsed.texture_offset]
        validation_input = replace(parsed, data=parsed.data[:end] + bytes(len(opaque_tail)) +
                                   parsed.data[parsed.texture_offset:])
    validate_writable_container(validation_input)
    stored = (zlib.compress(ptex, 6), zlib.compress(relo, 6) if relo else b"",
              zlib.compress(texture, 3) if texture is not None else parsed.texture_stored)
    sizes = len(ptex), len(relo), len(texture) if texture is not None else parsed.texture_raw_size
    header = list(parsed.header)
    output = bytearray(parsed.data[:parsed.ptex_offset])
    for index, (raw_size, compressed) in enumerate(zip(sizes, stored)):
        if index == 2:
            output.extend(opaque_tail)
        offset = align(len(output), 8)
        output.extend(bytes(offset - len(output)))
        output.extend(compressed)
        base = 9 + index * 3
        header[base:base + 3] = offset, raw_size, len(compressed)
    output.extend(parsed.data[parsed.texture_offset + parsed.texture_stored_size:])
    struct.pack_into(">18I", output, 0, *header)
    return bytes(output)


def font_pages(parsed, codes, font_path, cache, profile):
    from ignition_l10n.fonts import GLYPH_ALIASES, bake_atlas, missing_font_characters
    from ignition_l10n.formats import build_fonts, make_chunk, read_fonts, relo_block

    fonts = read_fonts(parsed.ptex_raw)
    if not fonts or not codes:
        return {}, {}, None, []
    image = next(chunk for chunk in parsed.ptex_chunks if chunk["tag"] == "PTEX")["data"]
    frame_count, texture_count, group = struct.unpack_from(">III", image, 16)
    frames = [image[28 + i * 40:68 + i * 40] for i in range(frame_count)]
    groups = [struct.unpack_from(">II", image, 16 + group + i * 8) for i in range(texture_count)]
    descriptors = [image[16 + pointer:68 + pointer] for pointer, _ in groups]
    offsets = [offset for _, offset in groups]
    if group != 12 + 40 * frame_count or any(len(item) != 52 for item in descriptors):
        raise ValueError("Unsupported Xbox PTEX descriptor layout")
    keys = [struct.unpack_from(">I", frame)[0] for frame in frames]
    if keys != sorted(set(keys)):
        raise ValueError("Expected sorted and unique Xbox PTEX keys")
    next_key = keys[-1] + 1
    missing = missing_font_characters(font_path, {GLYPH_ALIASES.get(cp, cp) for cp in codes if not chr(cp).isspace()})
    if missing:
        raise ValueError(f"Chinese font lacks {', '.join(f'U+{cp:04X}' for cp in sorted(missing))}")
    texture = bytearray(zlib.decompress(parsed.texture_stored))
    pages, stats = {}, []
    for font in fonts:
        added = codes - {glyph[1] for glyph in font["glyphs"]}
        if not added:
            continue
        height = struct.unpack_from(">I", font["descriptor"], 20)[0]
        if height not in pages:
            atlas = bake_atlas(font_path, height, codes, cache)
            width, rows = atlas["width"], atlas["height"]
            offset = align(len(texture), 4096)
            texture.extend(bytes(offset - len(texture)))
            texture.extend(tile_bc2(atlas["pixels"], width, rows))
            descriptor = list(profile)
            descriptor[7] = (descriptor[7] & ~(0x1FF << 22)) | ((width // 32) << 22)
            descriptor[9] = ((rows - 1) << 13) | (width - 1)
            frames.append(struct.pack(">I8fI", next_key, 0, 0, width - 1, 0,
                                      width - 1, rows - 1, 0, rows - 1, len(descriptors)))
            descriptors.append(struct.pack(">13I", *descriptor))
            offsets.append(offset)
            pages[height] = next_key, atlas["glyphs"]
            next_key += 1
        key, glyphs = pages[height]
        font["glyphs"].extend((key, *glyphs[cp]) for cp in sorted(added))
        stats.append({"font": f"{font['key']:08X}", "added_glyphs": len(added)})

    group = 12 + 40 * len(frames)
    table_end = group + len(descriptors) * 8
    table = b"".join(struct.pack(">II", table_end + 52 * i, offset)
                     for i, offset in enumerate(offsets))
    body = struct.pack(">III", len(frames), len(descriptors), group) + b"".join(frames)
    image_chunk = make_chunk(b"PTEX", body + table + b"".join(descriptors))
    image_relo = relo_block(b"PTEX", [8, *(group + 8 * i for i in range(len(descriptors)))])
    font_chunk, font_relo = build_fonts(parsed.ptex_raw, fonts)
    return {b"PTEX": image_chunk, b"FONT": font_chunk}, {b"PTEX": image_relo, b"FONT": font_relo}, texture, stats


def rebuild(source, table, font_path, cache, extra, profile):
    from ignition_l10n.formats import replace_chunks, replace_relo, validate_relo

    parsed = parse_resource(source.read_bytes())
    rows = read_text_records(list(parsed.ptex_chunks))
    replacements = replacements_for(rows, table)
    if not replacements and not extra:
        return None, {"translated": 0, "fonts": []}
    chunks, relocations, texture, fonts = font_pages(parsed, extra_glyphs(replacements.values()) | extra,
                                                    font_path, cache, profile)
    chunks[b"TEXT"] = translated_chunk(parsed.text_records, replacements)
    ptex = replace_chunks(parsed.ptex_raw, chunks)
    relo = replace_relo(parsed.relocation_raw, relocations)
    validate_relo(ptex, relo)
    result = encode_stz(parsed, ptex, relo, texture)
    decoded = parse_resource(result, allow_reserved_text_capacity=True)
    actual = read_text_records(list(decoded.ptex_chunks))
    expected = [replacements.get(int(row["key"], 16), row["source_text"]) for row in rows]
    if decoded.ptex_raw != ptex or decoded.relocation_raw != relo or [row["source_text"] for row in actual] != expected:
        raise ValueError("Rebuilt text or relocation mismatch")
    return result, {"translated": len(replacements), "fonts": fonts,
                    "sha256": hashlib.sha256(result).hexdigest()}


def rebuild_dat(path, table):
    from ignition_l10n.formats import replace_chunks, validate_relo

    original = path.read_bytes()
    chunks = iter_chunks(original)
    replacements = replacements_for(read_text_records(chunks), table)
    records, _ = canonical_text_chunk(single_chunk(chunks, "TEXT"))
    result = replace_chunks(original, {b"TEXT": translated_chunk(records, replacements)})
    validate_relo(result, path.with_suffix(".rel").read_bytes())
    actual = {row["key"]: row["source_text"] for row in read_text_records(iter_chunks(result))}
    if actual != {key: text for key, (_, text) in table.items()}:
        raise ValueError("Rebuilt DAT text mismatch")
    return result, {"translated": len(replacements), "fonts": [], "sha256": hashlib.sha256(result).hexdigest()}


def stage(args):
    sys.path.insert(0, str(args.font_tools.resolve()))
    from ignition_l10n.formats import Bundle

    source, dest = args.game.resolve(), args.output.resolve()
    if source == dest or dest.is_relative_to(source) or source.is_relative_to(dest):
        raise ValueError("Use a separate output directory outside the original game data")
    tables = translated_tables(args.draft)
    files = {path.stem: path for path in source.rglob("*_EN.stz")}
    native_dat = {path.stem: path for path in source.rglob("*_EN.dat")}
    shared_codes = extra_glyphs(text for group in ("MCMsgs_EN", "ESRB_EN", "PAAssets_EN")
                              for _, text in tables.get(group, {}).values())
    template = Bundle.read(files["software_hacking_EN"]).ptex
    images = next(ch["data"] for ch in iter_chunks(template) if ch["tag"] == "PTEX")
    group = struct.unpack_from(">I", images, 24)[0]
    pointer = struct.unpack_from(">I", images, 16 + group)[0]
    profile = struct.unpack_from(">13I", images, 16 + pointer)
    if profile[8] != 0x53 or profile[12] != 0x200:
        raise ValueError("Unrecognized source Xenos BC2 texture template")
    dest.mkdir(parents=True, exist_ok=False)
    report = {}
    stage_paths = set()
    for name, table in tables.items():
        if name in native_dat:
            path = native_dat[name]
            content, report[name] = rebuild_dat(path, table)
        else:
            path = files[name]
            extra = shared_codes if name in {"Frontend_EN", "popups_EN", "software_hacking_EN"} else set()
            content, report[name] = rebuild(path, table, args.font, args.cache, extra, profile)
        if content is not None:
            out = dest / path.relative_to(source)
            out.parent.mkdir(parents=True, exist_ok=True)
            out.write_bytes(content)
            stage_paths.add(path)
            print(f"{name} {report[name]['translated']} records", flush=True)
    for path in source.rglob("*"):
        if path.is_file() and path not in stage_paths:
            out = dest / path.relative_to(source)
            out.parent.mkdir(parents=True, exist_ok=True)
            try:
                os.link(path, out)
            except OSError:
                shutil.copyfile(path, out)
    (dest / DATA_MARKER).touch(exist_ok=False)
    args.report.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("game", "draft", "font", "output", "cache", "report"):
        parser.add_argument("--" + name, required=True, type=Path)
    parser.add_argument("--font-tools", type=Path, default=Path(__file__).resolve().parents[2] / "HLEIG/tools")
    stage(parser.parse_args())


if __name__ == "__main__":
    main()
