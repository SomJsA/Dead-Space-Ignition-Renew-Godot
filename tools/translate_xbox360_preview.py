"""Create an offline Simplified Chinese machine draft keyed by Xbox TEXT IDs."""

import argparse
import csv
import json
import re
from pathlib import Path

CONTROL = re.compile(r"(\{\d+(?:[^{}]*)\}|%\d*\$?[a-zA-Z]|<[^<>]+>|\r\n|[\n\r¶\uE000-\uF8FF])")
PLACEHOLDER = re.compile(r"STR_[A-Z0-9_]+\Z")
# Button glyphs from the original Xbox subtitle project's font atlas.
SUBTITLE_BUTTONS = str.maketrans(dict(zip("\uf000\uf001\uf002\uf003\uf004\uf005\uf006\uf007",
                                         ("B", "LB", "RB", "X", "Y", "A", "LT", "RT"))))


def load_terms():
    path = Path(__file__).resolve().parents[1] / "localization/xbox360-zh-CN-terms.json"
    return {source.casefold(): target for source, target in json.loads(path.read_text(encoding="utf-8")).items()}


def chinese_target(source, machine, terms):
    if PLACEHOLDER.fullmatch(source):
        return source
    level = re.fullmatch(r"Level (\d+)", source)
    if level:
        return f"第 {level[1]} 关"
    numbered_label = re.fullmatch(r"(Act|Story|Side Quest|Power Grid|Route|System) (\d+[A-D]?(?:\.\d+)?)", source)
    if numbered_label:
        name, number = numbered_label.groups()
        return f"第 {number} 幕" if name == "Act" else f"{terms[name.casefold()]} {number}"
    rank = re.fullmatch(r"(\d+)(?:st|nd|rd|th)", source)
    if rank:
        return f"第 {rank[1]} 名"
    challenge = re.fullmatch(
        r"(Trace Route|System Override|Hardware Crack) (\d+)(?: \(Act (\d+[A-D]?), Hack (\d+[A-D]?)\))?",
        source,
    )
    if challenge:
        name, number, act, hack = challenge.groups()
        label = f"{terms[name.casefold()]} {number}"
        return f"{label}（第 {act} 幕 · 破解 {hack}）" if act else label
    return terms.get(source.casefold(), machine)


def translate_texts(texts, model_dir):
    import torch
    from transformers import AutoModelForSeq2SeqLM, AutoTokenizer

    torch.set_num_threads(8)
    tokenizer = AutoTokenizer.from_pretrained(model_dir, local_files_only=True)
    model = AutoModelForSeq2SeqLM.from_pretrained(model_dir, local_files_only=True).eval()
    segments = sorted({part.strip() for text in texts if not PLACEHOLDER.fullmatch(text) for index, part in
                       enumerate(CONTROL.split(text)) if index % 2 == 0 and
                       re.search(r"[A-Za-z]", part)})
    translated = {}
    for start in range(0, len(segments), 32):
        batch = segments[start:start + 32]
        inputs = tokenizer([">>cmn_Hans<< " + line for line in batch],
                           padding=True, return_tensors="pt")
        with torch.inference_mode():
            output = model.generate(**inputs, num_beams=2, max_new_tokens=160)
        translated.update(zip(batch, tokenizer.batch_decode(output, skip_special_tokens=True)))

    result = {}
    for text in texts:
        if PLACEHOLDER.fullmatch(text):
            result[text] = text
            continue
        parts = CONTROL.split(text)
        for index in range(0, len(parts), 2):
            part = parts[index]
            converted = translated.get(part.strip())
            if converted:
                parts[index] = part.replace(part.strip(), converted, 1)
        result[text] = "".join(parts)
    return result


def format_time(seconds):
    milliseconds = round(seconds * 1000)
    hours, milliseconds = divmod(milliseconds, 3600000)
    minutes, milliseconds = divmod(milliseconds, 60000)
    seconds, milliseconds = divmod(milliseconds, 1000)
    return f"{hours:02}:{minutes:02}:{seconds:02},{milliseconds:03}"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("inventory", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--model", required=True)
    parser.add_argument("--cues", type=Path)
    args = parser.parse_args()
    inventory = json.loads(args.inventory.read_text(encoding="utf-8"))
    records = [record for resource in inventory["resources"]
               if resource["resource_id"].endswith("_EN") for record in resource["records"]]
    captions = {path.stem: json.loads(path.read_text(encoding="utf-8"))
                for path in sorted(args.cues.glob("*.json"))} if args.cues else {}
    draft_path = args.output / "xbox360-en-zh-CN-machine.tsv"
    prior = {}
    if draft_path.is_file():
        with draft_path.open(encoding="utf-8-sig", newline="") as stream:
            prior = {row["en"]: row["zh-CN"] for row in csv.DictReader(stream, delimiter="\t")}
    sources = {record["source_text"]["text"] for record in records}
    sources.update(cue["text"] for movie in captions.values() for cue in movie)
    terms = load_terms()
    missing = {source for source in sources
               if chinese_target(source, None, terms) is None and (source not in prior
                   or CONTROL.findall(source) != CONTROL.findall(prior[source]))}
    if missing:
        prior.update(translate_texts(missing, args.model))

    args.output.mkdir(parents=True, exist_ok=True)
    with draft_path.open("w", encoding="utf-8-sig", newline="") as stream:
        writer = csv.writer(stream, delimiter="\t")
        writer.writerow(["record_id", "source_sha256", "en", "zh-CN", "status"])
        for record in records:
            text = record["source_text"]
            source = text["text"]
            writer.writerow([record["record_id"], text["sha256"], source,
                             chinese_target(source, prior.get(source), terms), "machine-unreviewed"])

    caption_dir = args.output / "subtitles"
    caption_dir.mkdir(exist_ok=True)
    for name, cues in captions.items():
        for locale in ("en", "zh-CN"):
            blocks = []
            for index, cue in enumerate(cues, 1):
                source = cue["text"]
                text = source if locale == "en" else chinese_target(source, prior.get(source), terms)
                text = text.translate(SUBTITLE_BUTTONS).strip().replace("¶", "\n")
                blocks.append(f"{index}\n{format_time(cue['start'])} --> "
                              f"{format_time(cue['end'])}\n{text}\n\n")
            (caption_dir / f"{name}.{locale}.srt").write_text("".join(blocks), encoding="utf-8")
    print(f"{len(records)} draft records, {len(captions)} timed subtitle tracks")


if __name__ == "__main__":
    main()
