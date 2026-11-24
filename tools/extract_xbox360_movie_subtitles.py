"""Extract authored Xbox comic subtitle timing from the English STZ project."""

import argparse
import json
import struct
import zlib
from pathlib import Path


def u32(data, offset):
    return struct.unpack_from(">I", data, offset)[0]


def chunks(path):
    data = zlib.decompress(path.read_bytes()[72:])
    result = {}
    offset = 0
    while offset < len(data):
        tag, size = struct.unpack_from(">4sI", data, offset)
        if size < 16 or offset + size > len(data) or tag in result:
            raise ValueError(f"Invalid subtitle chunk {tag!r}")
        result[tag] = data[offset:offset + size]
        offset += size
    return result


def read_timeline(source):
    parts = chunks(source)
    text, objects, frames = (parts[tag] for tag in (b"TEXT", b"OBJS", b"KFRM"))
    strings = {}
    for index in range(u32(text, 24)):
        key, offset = struct.unpack_from(">II", text, 28 + index * 8)
        start = 16 + offset
        strings[key] = text[start:text.index(0, start)].decode("utf-8")
    entries = {}
    for index in range(u32(objects, 24)):
        key, kind, offset, _ = struct.unpack_from(">I4sII", objects, 28 + 16 * index)
        entries[key] = (kind, 16 + offset)
    timelines = {}
    for index in range(u32(frames, 16)):
        key, offset, count = struct.unpack_from(">IIH", frames, 20 + 20 * index)
        timelines[key] = (16 + offset, count)
    for group, (kind, offset) in sorted(entries.items(), key=lambda item: item[1][1]):
        if kind != b"GROP":
            continue
        count, children = struct.unpack_from(">II", objects, offset + 28)
        cues = []
        for index in range(count):
            child = u32(objects, 16 + children + 4 * index)
            kind, text_offset = entries[child]
            if kind != b"TEXT":
                continue
            key = u32(objects, text_offset + 4)
            start = None
            pos, count = timelines[child]
            for index in range(count):
                record = pos + 40 * index
                tick = u32(frames, record + 4)
                visible = frames[record + 31]
                if visible not in (0, 1):
                    raise ValueError(f"Invalid subtitle visibility for {child:08X}")
                if visible and start is None:
                    start = tick
                if not visible and start is not None:
                    if tick > start and strings[key].strip():
                        cues.append({"start": start / 60, "end": tick / 60,
                                     "text": strings[key], "key": f"{key:08X}"})
                    start = None
        if cues:
            yield group, sorted(cues, key=lambda cue: (cue["start"], cue["end"]))


def duration(path):
    with path.open("rb") as source:
        header = source.read(36)
    frames = struct.unpack_from("<I", header, 8)[0]
    numerator, denominator = struct.unpack_from("<II", header, 28)
    if header[:3] != b"BIK" or not numerator or not denominator:
        raise ValueError(f"Invalid Bink header in {path}")
    return frames * denominator / numerator


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("movies", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    # The project's ordered groups cover the comics followed by the three tutorials.
    # Comic3C_6 has no group between Comic3C_5 and Comic3D_1.
    movies = sorted((path for path in args.movies.glob("Comic*.bik")
                     if path.stem != "Comic3C_6"), key=lambda path: path.stem.lower())
    for prefix in ("HCMANUAL", "SOMANUAL", "TRMANUAL"):
        movies.extend(sorted(args.movies.glob(f"{prefix}*.bik")))
    groups = list(read_timeline(args.source))
    if len(groups) != len(movies):
        raise ValueError(f"Found {len(groups)} subtitle groups for {len(movies)} movies")
    args.output.mkdir(parents=True, exist_ok=True)
    count = 0
    for movie, (group, cues) in zip(movies, groups):
        seconds = duration(movie)
        last = max(cue["end"] for cue in cues)
        max_tail = 16 if movie.stem == "Comic3D_5" else 10
        if not seconds - max_tail <= last <= seconds + 0.1:
            raise ValueError(f"Subtitle group {group:08X} does not match duration of "
                             f"{movie.name} ({last:.2f}s vs {seconds:.2f}s)")
        path = args.output / f"{movie.stem}.json"
        path.write_text(json.dumps(cues, ensure_ascii=False, indent=2), encoding="utf-8")
        print(f"{movie.name} {group:08X} {len(cues)} cues {last:.2f}/{seconds:.2f}s")
        count += len(cues)
    print(f"{len(movies)} movies, {count} authored cues")


if __name__ == "__main__":
    main()
