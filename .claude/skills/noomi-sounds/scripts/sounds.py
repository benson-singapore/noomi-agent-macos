#!/usr/bin/env python3
"""管理 Noomi 内置音效：查询、下载加工、导入、新增、修改、删除、校验。

目录（唯一数据源）：Noomi/Resources/Sounds/sounds.json
音频：Noomi/Resources/Sounds/<rating>/sfx_<id>.m4a（AAC）
依赖 Python 标准库和 macOS 自带的 afconvert / afinfo；只有 prepare 需要 ffmpeg。
"""
import argparse
import array
import csv
import hashlib
import json
import math
import os
import re
import subprocess
import sys
import tempfile
import unicodedata
from pathlib import Path
from urllib.parse import urlparse

ROOT = Path(__file__).resolve().parents[4]
SOUNDS = ROOT / "Noomi/Resources/Sounds"
CATALOG = SOUNDS / "sounds.json"
MATERIAL = ROOT / "docs/audio"  # 原始素材和加工稿，git 忽略
RATINGS = {"daily": "日常", "adult": "成人"}
KINDS = {"action": "动作声", "ambience": "环境声"}
AUDIO = {".wav", ".mp3", ".m4a", ".aac", ".aif", ".aiff", ".caf", ".flac"}
BITRATE = "96000"
LOUDNESS, PEAK = -20.0, -1.5  # 目标响度 LUFS、真峰值上限 dB，与现有音效一致


def fail(message):
    sys.exit(f"错误：{message}")


def load():
    return json.loads(CATALOG.read_text("utf-8"))["sounds"] if CATALOG.exists() else []


def save(sounds):
    SOUNDS.mkdir(parents=True, exist_ok=True)
    text = json.dumps({"version": 1, "sounds": sounds}, ensure_ascii=False, indent=2) + "\n"
    draft = CATALOG.with_name(".sounds.json.tmp")
    draft.write_text(text, "utf-8")
    os.replace(draft, CATALOG)


def path_of(sound):
    return SOUNDS / sound["rating"] / sound["file"]


def find(sounds, sound_id):
    return next((s for s in sounds if s["id"] == sound_id), None)


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def duration(path):
    out = subprocess.run(["afinfo", str(path)], capture_output=True, text=True).stdout
    match = re.search(r"estimated duration: ([\d.]+)", out)
    return round(float(match[1]), 2) if match else 0


def check_id(sound_id):
    if not re.fullmatch(r"[a-z][a-z0-9_]*", sound_id):
        fail(f"id「{sound_id}」只能用小写字母、数字和下划线，并以字母开头")


def forbidden(license_name):
    return bool(re.search(r"\b(NC|ND|SA)\b|noncommercial|noderiv|sharealike|sampling", license_name, re.I))


def encode(source, target):
    """先转到临时文件，成功后才替换，失败不会损坏现有音效。"""
    target.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as folder:
        draft = Path(folder) / "sound.m4a"
        run = subprocess.run(["afconvert", str(source), str(draft), "-f", "m4af", "-d", "aac", "-b", BITRATE, "-q", "127"],
                             capture_output=True, text=True)
        if run.returncode or duration(draft) <= 0:
            fail(f"转码失败 {source.name}：{run.stderr.strip()}")
        target.write_bytes(draft.read_bytes())


def put(sounds, source, info, replace):
    """新增或替换一条，返回结果说明。"""
    check_id(info["id"])
    if source.suffix.lower() not in AUDIO:
        fail(f"不支持的格式：{source.name}")
    if forbidden(info["license"]):
        fail(f"{info['id']}：{info['license']} 限制商用、改动或要求相同方式共享，不能集成")
    info["digest"] = digest(source)
    twin = next((s for s in sounds if s["digest"] == info["digest"] and s["id"] != info["id"]), None)
    if twin:
        return f"跳过 {info['id']}：与 {twin['id']}（{RATINGS[twin['rating']]}）内容相同"
    old = find(sounds, info["id"])
    if old and not replace:
        same = old["digest"] == info["digest"]
        return f"跳过 {info['id']}：" + ("没有变化" if same else "id 已存在，音频不同；要更新请加 --replace")
    info["file"] = f"sfx_{info['id']}.m4a"
    encode(source, path_of(info))
    info["duration"] = duration(path_of(info))
    if old:
        if path_of(old) != path_of(info):
            path_of(old).unlink(missing_ok=True)
        sounds[sounds.index(old)] = info
    else:
        sounds.append(info)
    save(sounds)
    return f"{'更新' if old else '新增'} {info['id']}（{RATINGS[info['rating']]}，{info['duration']}s）"


def record(sound_id, name, rating, category, scene, kind, vocal, license_name, author, source):
    return {"id": sound_id, "name": name, "rating": rating, "category": category, "scene": scene,
            "kind": kind, "vocal": vocal, "file": "", "duration": 0, "license": license_name,
            "author": author, "source": source, "digest": ""}


def cmd_list(args):
    picked = [s for s in load()
              if args.rating in (None, s["rating"])
              and args.category in (None, s["category"])
              and args.kind in (None, s["kind"])
              and (not args.search or args.search.lower() in
                   " ".join((s["id"], s["name"], s["category"], s["scene"])).lower())]
    if args.json:
        print(json.dumps(picked, ensure_ascii=False, indent=2))
        return
    for rating, title in RATINGS.items():
        group = [s for s in picked if s["rating"] == rating]
        if not group:
            continue
        size = sum(path_of(s).stat().st_size for s in group if path_of(s).exists())
        print(f"\n## {title}（{rating}）：{len(group)} 条，{size / 1e6:.1f} MB")
        for category in dict.fromkeys(s["category"] for s in group):
            print(f"\n[{category}]")
            for s in (s for s in group if s["category"] == category):
                notes = [KINDS[s["kind"]]] + (["含人声"] if s["vocal"] else []) + [s["license"]]
                print(f"  {s['id']} | {s['name']} | {s['duration']}s | {' · '.join(notes)}"
                      + (f" | {s['scene']}" if s["scene"] else ""))
    print(f"\n共 {len(picked)} 条")


def ffmpeg(*options):
    run = subprocess.run(["ffmpeg", "-hide_banner", "-nostdin", "-nostats", *map(str, options)], capture_output=True)
    if run.returncode:
        fail(f"ffmpeg 处理失败：{run.stderr.decode(errors='replace').strip()[-400:]}")
    return run


def measure(path):
    """整体响度 LUFS 和真峰值 dB。"""
    report = ffmpeg("-i", path, "-af", "ebur128=peak=true", "-f", "null", "-").stderr.decode(errors="replace")
    report = report[report.rfind("Summary:"):]
    loudness = re.search(r"I:\s+(-?[\d.]+|-inf) LUFS", report)
    peak = re.search(r"Peak:\s+(-?[\d.]+|-inf) dBFS", report)
    if not loudness or not peak or peak[1] == "-inf":
        fail("测不出响度，音频可能是空的")
    return float(loudness[1]), float(peak[1])


def onset(path):
    """主要声音从第几秒开始：首个响度接近最响处（相差 12 dB 内）的 0.1 秒。"""
    raw = ffmpeg("-v", "error", "-i", path, "-ac", 1, "-ar", 16000, "-f", "s16le", "-").stdout
    samples = array.array("h", raw)
    levels = [math.sqrt(sum(x * x for x in samples[i:i + 1600]) / 1600) for i in range(0, len(samples), 1600)]
    loudest = max(levels, default=0)
    return next((i / 10 for i, level in enumerate(levels) if level >= loudest / 4), 0)


def cmd_prepare(args):
    check_id(args.id)
    if args.length is not None and args.length <= 0 or args.begin < 0:
        fail("--from 不能小于 0，--length 必须大于 0")
    originals, prepared = MATERIAL / "originals", MATERIAL / "prepared"
    originals.mkdir(parents=True, exist_ok=True)
    prepared.mkdir(parents=True, exist_ok=True)
    if args.input.startswith("https://"):
        source = originals / (args.id + (Path(urlparse(args.input).path).suffix.lower() or ".audio"))
        draft = source.with_name(source.name + ".part")
        run = subprocess.run(["curl", "-fsSL", "--proto", "=https", "--proto-redir", "=https", "--max-time", "120",
                              "-A", "Mozilla/5.0", "-o", str(draft), "--", args.input], capture_output=True, text=True)
        if run.returncode:
            draft.unlink(missing_ok=True)
            fail(f"下载失败：{run.stderr.strip()}")
        # 有的网站地址写错也返回 200，内容却是网页。
        probe = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "a", "-show_entries", "stream=codec_name",
                                "-of", "csv=p=0", str(draft)], capture_output=True, text=True)
        if probe.returncode or not probe.stdout.strip():
            draft.unlink(missing_ok=True)
            fail("下载到的不是音频，请回来源页核对地址")
        os.replace(draft, source)
    else:
        source = Path(args.input).expanduser()
        if not source.is_file():
            fail(f"找不到 {source}（网址只支持 https）")
    target = prepared / f"{args.id}.wav"
    if source.resolve() == target.resolve():
        fail("输入不能是加工稿本身，请用原始文件")
    with tempfile.TemporaryDirectory() as folder:
        cut = Path(folder) / "cut.wav"
        length = [] if args.length is None else ["-t", args.length]
        ffmpeg("-y", "-ss", args.begin, *length, "-i", source, "-vn", "-ac", 2, "-ar", 44100, "-c:a", "pcm_f32le", cut)
        seconds = duration(cut)
        if seconds <= 0:
            fail("截取后没有内容，请检查 --from 和 --length")
        # 先把峰值提到上限再测：原始录音太轻时，直接测会低于响度计的门限。
        loud = Path(folder) / "loud.wav"
        ffmpeg("-y", "-i", cut, "-af", f"volume={PEAK - measure(cut)[1]:.2f}dB", "-c:a", "pcm_f32le", loud)
        loudness, _ = measure(loud)
        # 太短的声音测不出整体响度，只按峰值对齐，留 3 dB 余量。
        gain, limiter = -3.0, ""
        if loudness > -60:
            gain = min(0, LOUDNESS - loudness)
            # 零星的尖峰会让整条过轻：差得太多时再提一些，并压住尖峰。
            extra = min(10, max(0, LOUDNESS - loudness - 8))
            if extra:
                gain, limiter = extra, f"alimiter=limit={PEAK - 1}dB:level=false,"
        fade = min(args.fade, seconds / 4)
        shaped = Path(folder) / "shaped.wav"
        ffmpeg("-y", "-i", loud, "-af", f"volume={gain:.2f}dB,{limiter}afade=t=in:d={min(fade, 0.05):.3f},"
               f"afade=t=out:st={seconds - fade:.3f}:d={fade:.3f}", "-c:a", "pcm_f32le", shaped)
        # 限幅只管采样值，真峰值仍可能略超，最后再收一次。
        trim = min(0, PEAK - measure(shaped)[1])
        ffmpeg("-y", "-i", shaped, "-af", f"volume={trim:.2f}dB", "-c:a", "pcm_s16le", "-bitexact", target)
    loudness, peak = measure(target)
    begin = onset(target)
    print(f"原始文件：{source}\n加工稿：{target}")
    print(f"时长 {seconds}s，响度 {loudness} LUFS，峰值 {peak} dB，主要声音始于 {begin}s")
    if begin >= 0.6:
        print(f"开头偏空：可用更大的 --from 重做，或入库后 set {args.id} --start {begin - 0.2:.1f}")


def cmd_add(args):
    source = Path(args.file).expanduser()
    if not source.is_file():
        fail(f"找不到 {source}")
    sounds = load()
    print(put(sounds, source, record(args.id, args.name, args.rating, args.category, args.scene, args.kind,
                                     args.vocal == "yes", args.license, args.author, args.source), args.replace))


def cmd_import(args):
    pack = Path(args.pack).expanduser()
    manifest = pack / "LICENSE_MANIFEST.csv"
    if not manifest.is_file():
        fail(f"{pack} 里没有 LICENSE_MANIFEST.csv")
    # 文件名可能是 NFD（macOS 解压所得），统一成 NFC 再比对。
    files = {unicodedata.normalize("NFC", p.name): p for p in (pack / "sounds").iterdir()}
    with manifest.open(encoding="utf-8-sig", newline="") as handle:
        rows = list(csv.DictReader(handle))
    sounds = load()
    for row in rows:
        name = unicodedata.normalize("NFC", row["file"])
        if name not in files:
            print(f"跳过 {name}：清单里有，文件不存在")
            continue
        sound_id = re.search(r"[A-Za-z][A-Za-z0-9_]*$", Path(name).stem)
        if not sound_id:
            print(f"跳过 {name}：文件名里没有英文 id")
            continue
        sound_id = sound_id[0].lower()
        old = find(sounds, sound_id) or {}
        scene = row.get("moments_scene") or row.get("usage") or ""
        scene = "" if re.fullmatch(r"v\d+( 同款)?", scene) else scene
        info = record(sound_id, row["name_zh"], args.rating, re.sub(r"^\d+_", "", row["category"]), scene,
                      row.get("kind") or old.get("kind", "action"),
                      row["vocal"] == "yes" if row.get("vocal") else old.get("vocal", False),
                      row["license"], row["author"], row["source_page"])
        print(put(sounds, files[name], info, args.replace))
    for name in sorted(files.keys() - {unicodedata.normalize("NFC", r["file"]) for r in rows}):
        if Path(name).suffix.lower() in AUDIO:
            print(f"未导入 {name}：清单里没有授权信息")


def cmd_set(args):
    changes = {k: v for k in ("name", "rating", "category", "scene", "kind", "license", "author", "source")
               if (v := getattr(args, k)) is not None}
    if args.start is not None:
        changes["start"] = args.start
    if args.vocal:
        changes["vocal"] = args.vocal == "yes"
    if not changes:
        fail("没有指定要修改的字段")
    if forbidden(changes.get("license", "")):
        fail("该授权限制商用、改动或要求相同方式共享")
    sounds = load()
    picked = [find(sounds, i) or fail(f"没有 {i}") for i in args.ids]
    for sound in picked:
        before = path_of(sound)
        sound.update(changes)
        after = path_of(sound)
        if before != after:
            after.parent.mkdir(parents=True, exist_ok=True)
            os.replace(before, after)
    save(sounds)
    print(f"已修改 {len(picked)} 条：{'、'.join(args.ids)}")


def cmd_remove(args):
    sounds = load()
    picked = [find(sounds, i) or fail(f"没有 {i}") for i in args.ids]
    save([s for s in sounds if s not in picked])
    for sound in picked:
        path_of(sound).unlink(missing_ok=True)
        print(f"已删除 {sound['id']}（{sound['name']}）")


def cmd_check(_):
    sounds = load()
    problems = []
    ids = [s["id"] for s in sounds]
    problems += [f"id 重复：{i}" for i in sorted({i for i in ids if ids.count(i) > 1})]
    for s in sounds:
        if s["rating"] not in RATINGS or s["kind"] not in KINDS:
            problems.append(f"{s['id']}：rating 或 kind 无效")
        elif not path_of(s).is_file():
            problems.append(f"{s['id']}：缺少音频文件")
        elif duration(path_of(s)) <= 0:
            problems.append(f"{s['id']}：音频无法读取")
        if forbidden(s["license"]):
            problems.append(f"{s['id']}：授权 {s['license']} 不可用")
        if not s["license"] or not s["author"]:
            problems.append(f"{s['id']}：缺少授权或作者")
        if s["license"].startswith("CC BY") and not s["source"].startswith("http"):
            problems.append(f"{s['id']}：需要署名，但没有来源链接")
    known = {path_of(s) for s in sounds}
    problems += [f"目录外的文件：{p.relative_to(SOUNDS)}" for p in SOUNDS.rglob("*.m4a") if p not in known]
    print("\n".join(problems) or f"正常：{len(sounds)} 条，目录与文件一致")
    sys.exit(bool(problems))


def main():
    parser = argparse.ArgumentParser(description="管理 Noomi 内置音效")
    commands = parser.add_subparsers(required=True)

    p = commands.add_parser("list", help="查询")
    p.add_argument("--rating", choices=RATINGS)
    p.add_argument("--category")
    p.add_argument("--kind", choices=KINDS)
    p.add_argument("--search")
    p.add_argument("--json", action="store_true")
    p.set_defaults(run=cmd_list)

    p = commands.add_parser("prepare", help="下载并加工素材（裁剪、统一响度），不入库")
    p.add_argument("input", help="https 直链或本地文件")
    p.add_argument("--id", required=True)
    p.add_argument("--from", dest="begin", type=float, default=0, help="从第几秒开始截取")
    p.add_argument("--length", type=float, help="截取多少秒，默认到结尾")
    p.add_argument("--fade", type=float, default=0.3, help="结尾淡出秒数")
    p.set_defaults(run=cmd_prepare)

    p = commands.add_parser("add", help="新增或替换一条")
    p.add_argument("file")
    for name in ("id", "name", "category", "license", "author"):
        p.add_argument(f"--{name}", required=True)
    p.add_argument("--rating", choices=RATINGS, required=True)
    p.add_argument("--source", default="", help="来源链接，CC BY 必填")
    p.add_argument("--scene", default="", help="适用场景")
    p.add_argument("--kind", choices=KINDS, default="action")
    p.add_argument("--vocal", choices=("yes", "no"), default="no", help="是否含人声")
    p.add_argument("--replace", action="store_true")
    p.set_defaults(run=cmd_add)

    p = commands.add_parser("import", help="导入整包（LICENSE_MANIFEST.csv + sounds/）")
    p.add_argument("pack")
    p.add_argument("--rating", choices=RATINGS, required=True)
    p.add_argument("--replace", action="store_true", help="更新已存在的 id")
    p.set_defaults(run=cmd_import)

    p = commands.add_parser("set", help="修改信息，可一次多条")
    p.add_argument("ids", nargs="+")
    for name in ("name", "category", "scene", "license", "author", "source"):
        p.add_argument(f"--{name}")
    p.add_argument("--rating", choices=RATINGS)
    p.add_argument("--kind", choices=KINDS)
    p.add_argument("--vocal", choices=("yes", "no"))
    p.add_argument("--start", type=float, help="从第几秒开始播，用来跳过开头的空白")
    p.set_defaults(run=cmd_set)

    p = commands.add_parser("remove", help="删除，可一次多条")
    p.add_argument("ids", nargs="+")
    p.set_defaults(run=cmd_remove)

    commands.add_parser("check", help="校验目录与文件").set_defaults(run=cmd_check)
    args = parser.parse_args()
    args.run(args)


if __name__ == "__main__":
    main()
