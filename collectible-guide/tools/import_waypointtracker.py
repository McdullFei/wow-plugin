#!/usr/bin/env python3
"""Convert Waypoint Tracker 1.6.0 (WTL1) data into CollectibleGuide builtin data.

Input: WaypointTracker-v1.6.0.zip from the official NetEase CDN.
Only WaypointTracker_Data files World.lua / Curated.lua / Forever.lua /
ReferenceData.lua (positions and associations) are consumed. No other addon's
data is imported.

Output:
  CollectibleGuide/DataBuiltin.lua  (loaded by the addon, no runtime dependency)
  tools/import_report.json          (counts, samples, source hash)

Usage:
  python3 tools/import_waypointtracker.py
  python3 tools/import_waypointtracker.py --zip /path/to/WaypointTracker-v1.6.0.zip
  python3 tools/import_waypointtracker.py --check
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_ZIP = ROOT / "tools" / "upstream" / "WaypointTracker-v1.6.0.zip"
DEFAULT_OUTPUT = ROOT / "CollectibleGuide" / "DataBuiltin.lua"
DEFAULT_REPORT = ROOT / "tools" / "import_report.json"

SOURCE_URL = "https://uires.w.163.com/file/b6c809aba3f34d1f9c671aee395480eb/WaypointTracker-v1.6.0.zip"
DATA_DIR = "WaypointTracker_Data/"
DATA_FILES = [
    "WaypointTracker_Data/World.lua",
    "WaypointTracker_Data/Curated.lua",
    "WaypointTracker_Data/Forever.lua",
    "WaypointTracker_Data/ReferenceData.lua",
]

# Higher value wins for names/titles. Positions and associations are unioned.
STORE_PRIORITY = {
    "community": 5,
    "att": 4,
    "att-source-recovery-v2": 3,
    "world": 2,
    "pfquest-references": 1,
}

BLOCK_RE = re.compile(r"\[==\[\r?\n(.*?)\r?\n\]==\]", re.S)
REF_RE = re.compile(r"([UOI])(\d+)")
GENERIC_LABEL_RE = re.compile(r"Object #\d+", re.I)
QUEST_CATEGORY = "quest-object"
CATEGORY_KEYS = ("questObjects",)
CATEGORY_NAMES = {
    "questObjects": QUEST_CATEGORY,
}



def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def read_data_files(zip_path: Path) -> dict[str, str]:
    texts: dict[str, str] = {}
    with zipfile.ZipFile(zip_path) as archive:
        for name in DATA_FILES:
            texts[name] = archive.read(name).decode("utf-8")
    return texts


def iter_wtl1_blocks(text: str):
    for match in BLOCK_RE.finditer(text):
        body = match.group(1)
        first_line = body.split("\n", 1)[0].rstrip("\r")
        if not first_line.startswith("WTL1\t"):
            continue
        header = first_line.split("\t")
        store = header[1] if len(header) > 1 else "unknown"
        yield store, body.split("\n")[1:]


def parse_area(value: str):
    """Parse 'map:x,y' or 'map:x,y,x,y;...' into [(map,x,y)] 0-1000 units."""
    out = []
    for segment in (value or "").split(";"):
        segment = segment.strip()
        if not segment or ":" not in segment:
            continue
        map_part, coords_part = segment.split(":", 1)
        if not map_part.strip().isdigit():
            continue
        map_id = int(map_part.strip())
        numbers = []
        for piece in coords_part.split(","):
            piece = piece.strip()
            if piece.lstrip("-").isdigit():
                numbers.append(int(piece))
        for index in range(0, len(numbers) - 1, 2):
            x, y = numbers[index], numbers[index + 1]
            if 0 <= x <= 1000 and 0 <= y <= 1000 and map_id > 0:
                out.append((map_id, x, y))
    return out


def parse_refs(value: str):
    objects, items, units = set(), set(), set()
    for prefix, number in REF_RE.findall(value or ""):
        target = int(number)
        if prefix == "O":
            objects.add(target)
        elif prefix == "I":
            items.add(target)
        else:
            units.add(target)
    return objects, items, units


def store_rank(store: str) -> int:
    return STORE_PRIORITY.get(store, 0)


class ImportData:
    def __init__(self):
        self.objects: dict[int, dict] = {}
        self.quests: dict[int, dict] = {}
        self.items: dict[int, dict] = {}
        self.invalid = 0
        self.duplicate_records = 0
        self.stores_seen = set()

    def object_record(self, object_id: int) -> dict:
        return self.objects.setdefault(object_id, {
            "name": "",
            "name_rank": -1,
            "spots": set(),
        })

    def quest_record(self, quest_id: int) -> dict:
        return self.quests.setdefault(quest_id, {
            "title": "",
            "title_rank": -1,
            "areas": set(),
            "object_refs": set(),
            "objective_refs": set(),
            "item_refs": set(),
        })

    def item_record(self, item_id: int) -> dict:
        return self.items.setdefault(item_id, {
            "name": "",
            "name_rank": -1,
            "description": "",
            "objects": set(),
        })

    def add_object(self, store: str, fields: list[str]):
        if len(fields) < 4 or not fields[1].isdigit():
            self.invalid += 1
            return
        object_id = int(fields[1])
        name = fields[2].strip()
        record = self.object_record(object_id)
        rank = store_rank(store)
        if name and rank > record["name_rank"]:
            record["name"] = name
            record["name_rank"] = rank
        before = len(record["spots"])
        record["spots"].update(parse_area(fields[3]))
        if len(record["spots"]) == before:
            self.duplicate_records += 1

    def add_quest(self, store: str, fields: list[str]):
        if len(fields) < 2 or not fields[1].isdigit():
            self.invalid += 1
            return
        fields = fields + [""] * (11 - len(fields))
        quest_id = int(fields[1])
        record = self.quest_record(quest_id)
        rank = store_rank(store)
        title = fields[2].strip()
        if title and rank > record["title_rank"]:
            record["title"] = title
            record["title_rank"] = rank
        record["areas"].update(parse_area(fields[6]))
        for value in (fields[4], fields[5], fields[9]):
            objects, items, _units = parse_refs(value)
            record["object_refs"].update(objects)
            record["item_refs"].update(items)
        objective_objects, _objective_items, _objective_units = parse_refs(fields[9])
        record["objective_refs"].update(objective_objects)

    def add_item(self, store: str, fields: list[str]):
        if len(fields) < 3 or not fields[1].isdigit():
            self.invalid += 1
            return
        fields = fields + [""] * (5 - len(fields))
        item_id = int(fields[1])
        record = self.item_record(item_id)
        rank = store_rank(store)
        name = fields[2].strip()
        if name and rank > record["name_rank"]:
            record["name"] = name
            record["name_rank"] = rank
        objects, _items, _units = parse_refs(fields[3])
        record["objects"].update(objects)

    def feed(self, store: str, lines: list[str]):
        self.stores_seen.add(store)
        for raw in lines:
            line = raw.rstrip("\r")
            if not line or line.startswith("--"):
                continue
            fields = line.split("\t")
            tag = fields[0]
            if tag == "O":
                self.add_object(store, fields)
            elif tag == "Q":
                self.add_quest(store, fields)
            elif tag == "I":
                self.add_item(store, fields)


def coordinate(value: int) -> float:
    return round(value / 10.0, 1)


def format_number(value: float) -> str:
    text = f"{value:.1f}"
    if text.endswith(".0"):
        text = text[:-2]
    return text


def lua_quote(value: str) -> str:
    out = []
    for char in value:
        code = ord(char)
        if char == "\\":
            out.append("\\\\")
        elif char == '"':
            out.append('\\"')
        elif char == "\n":
            out.append("\\n")
        elif char == "\r":
            out.append("\\r")
        elif char == "\t":
            out.append("\\t")
        elif code < 32:
            out.append("\\%03d" % code)
        else:
            out.append(char)
    return '"' + "".join(out) + '"'


def lua_list(values) -> str:
    return "{" + ", ".join(str(value) for value in values) + "}"


def build_entries(data: ImportData):
    # Reverse item -> object associations from I records.
    item_objects: dict[int, set[int]] = {}
    for item_id, record in data.items.items():
        for object_id in record["objects"]:
            item_objects.setdefault(object_id, set()).add(item_id)

    # Reverse quest -> object associations from Q giver/ender/needs.
    object_quests: dict[int, set[int]] = {}
    objective_quests: dict[int, set[int]] = {}
    for quest_id, record in data.quests.items():
        for object_id in record["object_refs"]:
            object_quests.setdefault(object_id, set()).add(quest_id)
        for object_id in record["objective_refs"]:
            objective_quests.setdefault(object_id, set()).add(quest_id)

    entries = []
    category_entries = {key: 0 for key in CATEGORY_KEYS}
    category_objects = {key: set() for key in CATEGORY_KEYS}
    source_object_entries = sum(
        len(record["spots"]) for record in data.objects.values()
    )
    source_quest_entries = sum(
        len(record["areas"]) for record in data.quests.values()
    )

    for object_id in sorted(data.objects):
        record = data.objects[object_id]
        if not record["spots"]:
            continue
        objective_quest_ids = sorted(objective_quests.get(object_id, set()))
        if not objective_quest_ids:
            continue
        label = record["name"].strip()
        if not label or GENERIC_LABEL_RE.fullmatch(label):
            continue
        item_ids = sorted(item_objects.get(object_id, set()))
        quest_ids = sorted(object_quests.get(object_id, set()))
        category_key = "questObjects"
        category_objects[category_key].add(object_id)
        for map_id, x, y in sorted(record["spots"]):
            entry = {
                "id": f"wt:o:{object_id}:{map_id}:{x}:{y}",
                "source": "builtin",
                "mapID": map_id,
                "x": coordinate(x),
                "y": coordinate(y),
                "label": label,
                "confidence": "exact",
                "kind": "object",
                "objectID": object_id,
                "category": QUEST_CATEGORY,
                "objectiveQuestIDs": objective_quest_ids,
            }
            if item_ids:
                entry["itemIDs"] = item_ids
            if len(item_ids) == 1:
                entry["itemID"] = item_ids[0]
            if quest_ids:
                entry["questIDs"] = quest_ids
            category_entries[category_key] += 1
            entries.append(entry)

    # Quest area records are intentionally not emitted. Only O records that
    # Q needs reference as object objectives are kept; giver/ender-only
    # objects, item-drop associations, library books and profession nodes
    # are not enough on their own.

    entries.sort(key=lambda entry: (
        entry["mapID"],
        0 if entry["kind"] == "object" else 1,
        entry.get("objectID", entry.get("questID", 0)),
        entry["x"],
        entry["y"],
    ))

    seen = set()
    duplicates = 0
    for entry in entries:
        if entry["id"] in seen:
            duplicates += 1
        seen.add(entry["id"])

    quest_objects = len(set().union(*category_objects.values())) if category_objects else 0
    quest_object_entries = sum(category_entries.values())

    stats = {
        "schema": 1,
        "sourceAddon": "WaypointTracker 1.6.0",
        "sourceData": "WaypointTracker_Data (WTL1)",
        "dataBuild": "1.60.1.71139",
        "dataDate": "2026-12-01",
        "stores": sorted(data.stores_seen),
        "objectsParsed": len(data.objects),
        "objectsWithCoords": sum(1 for record in data.objects.values() if record["spots"]),
        "objectEntries": sum(1 for entry in entries if entry["kind"] == "object"),
        "questObjects": quest_objects,
        "excludedObjects": (
            sum(1 for record in data.objects.values() if record["spots"])
            - quest_objects
        ),
        "excludedObjectEntries": source_object_entries - quest_object_entries,
        "questsParsed": len(data.quests),
        "questsWithArea": sum(1 for record in data.quests.values() if record["areas"]),
        "questEntries": sum(1 for entry in entries if entry["kind"] == "quest"),
        "excludedQuestEntries": source_quest_entries,
        "itemsParsed": len(data.items),
        "maps": len({entry["mapID"] for entry in entries}),
        "categories": dict(category_entries),
        "duplicateIds": duplicates,
        "duplicateRecords": data.duplicate_records,
        "invalidRecords": data.invalid,
    }

    report = {
        "source": {
            "zip": "tools/upstream/WaypointTracker-v1.6.0.zip",
            "url": SOURCE_URL,
            "sha256": "",
            "addonVersion": "1.6.0",
            "dataBuild": "1.60.1.71139",
        },
        "counts": stats,
        "filter": {
            "policy": "只保留 Q needs 中 object 目标直接引用的 O 对象",
            "questAreaEntries": "不生成 wt:q:* 条目；Q 记录仅用于对象关联",
            "objectRule": [
                "Q 字段 9（needs）中的 O 引用才保留",
                "仅作为 giver/ender 的对象不保留",
                "无名 Object #<id> 对象不保留",
            ],
            "itemDrops": (
                "I 记录能识别对象→任务物品来源，但会把图书馆书籍、草药/矿石"
                "等非直接任务对象带回，因此本版本不启用"
            ),
            "dropped": "非任务对象、任务 giver/ender、无名对象、图书馆书籍与全部任务区域条目",
            "categories": dict(category_entries),
        },
        "samples": {
            "object": None,
            "arathi": None,
        },
        "output": {
            "path": "CollectibleGuide/DataBuiltin.lua",
            "sha256": "",
            "entries": len(entries),
        },
    }
    return entries, stats, report


def sample_entries(entries):
    samples = {}
    for entry in entries:
        if entry.get("objectID") == 138492:
            samples["object"] = entry
        if entry.get("mapID") == 1417 and entry.get("objectID") == 423569:
            samples["arathi"] = entry
    return samples


def render_lua(entries, stats) -> str:
    lines = [
        "-- Generated by tools/import_waypointtracker.py -- do not edit by hand.",
        "-- Source: WaypointTracker 1.6.0 (sanjaygbhat), WaypointTracker_Data WTL1.",
        "-- Data from ForeverDB.net; full attribution: THIRD_PARTY_NOTICES.md.",
        "-- Coordinates: upstream 0-1000 (0.1%) converted to addon 0-100.",
        "local ADDON_NAME, ns = ...",
        "if type(ns) ~= \"table\" then ns = {} end",
        "local D = ns.Data",
        "if not D then return end",
        "",
        "D.builtinStats = {",
    ]
    for key in (
        "schema", "sourceAddon", "sourceData", "dataBuild", "dataDate",
        "objectsParsed", "objectsWithCoords", "objectEntries",
        "questObjects", "excludedObjects", "excludedObjectEntries",
        "questsParsed", "questsWithArea", "questEntries", "excludedQuestEntries",
        "itemsParsed", "maps",
        "duplicateIds", "duplicateRecords", "invalidRecords",
    ):
        value = stats[key]
        if isinstance(value, str):
            lines.append(f"    {key} = {lua_quote(value)},")
        else:
            lines.append(f"    {key} = {value},")
    lines.append("    categories = {")
    for key in CATEGORY_KEYS:
        lines.append(f"        {key} = {stats['categories'][key]},")
    lines.append("    },")
    lines.append("    stores = " + lua_list(
        [lua_quote(store) for store in stats["stores"]]) + ",")
    lines.append("}")
    lines.append("")
    lines.append("local entries = {")

    ordered_keys = [
        "id", "source", "mapID", "x", "y", "label", "confidence", "kind",
        "objectID", "itemIDs", "itemID", "questIDs", "objectiveQuestIDs",
        "category",
    ]
    for entry in entries:
        parts = []
        for key in ordered_keys:
            if key not in entry:
                continue
            value = entry[key]
            if isinstance(value, str):
                parts.append(f"{key} = {lua_quote(value)}")
            elif isinstance(value, bool):
                parts.append(f"{key} = {'true' if value else 'false'}")
            elif isinstance(value, (int, float)):
                if isinstance(value, float):
                    parts.append(f"{key} = {format_number(value)}")
                else:
                    parts.append(f"{key} = {value}")
            elif isinstance(value, list):
                parts.append(f"{key} = {lua_list(value)}")
        lines.append("  { " + ", ".join(parts) + " },")
    lines.append("}")
    lines.append("")
    lines.append("D:SetBuiltin(entries)")
    lines.append("")
    return "\n".join(lines)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--zip", type=Path, default=DEFAULT_ZIP)
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT)
    parser.add_argument("--report", type=Path, default=DEFAULT_REPORT)
    parser.add_argument("--check", action="store_true",
                        help="只校验输出是否与生成结果一致，不写文件")
    args = parser.parse_args()

    zip_path = args.zip
    if not zip_path.exists():
        print(f"找不到上游压缩包：{zip_path}", file=sys.stderr)
        print(f"下载地址：{SOURCE_URL}", file=sys.stderr)
        return 2

    data = ImportData()
    for text in read_data_files(zip_path).values():
        for store, lines in iter_wtl1_blocks(text):
            data.feed(store, lines)

    entries, stats, report = build_entries(data)
    samples = sample_entries(entries)
    report["samples"] = samples

    if stats["duplicateIds"]:
        print(f"生成结果存在重复 ID：{stats['duplicateIds']}", file=sys.stderr)
        return 3

    lua_text = render_lua(entries, stats)
    report["source"]["sha256"] = sha256(zip_path)
    report["output"]["sha256"] = hashlib.sha256(lua_text.encode("utf-8")).hexdigest()

    if args.check:
        current = args.output.read_text(encoding="utf-8") if args.output.exists() else ""
        if current != lua_text:
            print(f"输出不一致：{args.output}", file=sys.stderr)
            return 1
        print(f"输出一致：{args.output}")
        return 0

    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(lua_text, encoding="utf-8")
    args.report.parent.mkdir(parents=True, exist_ok=True)
    args.report.write_text(
        json.dumps(report, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
        encoding="utf-8",
    )

    print(f"已生成 {args.output}")
    print(f"数据构建：{stats['dataBuild']}，条目 {len(entries)}（任务对象 {stats['questObjects']} 个）")
    print(f"地图 {stats['maps']}，剔除对象 {stats['excludedObjects']} 个 / 任务区域 {stats['excludedQuestEntries']} 条")
    print(f"报告 {args.report}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
