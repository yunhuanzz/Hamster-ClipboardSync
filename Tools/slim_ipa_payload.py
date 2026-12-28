#!/usr/bin/env python3
"""CI 打包瘦身: 去掉 .app 里重复的源词典文本 (build-105 IPA 162MB -> ~78MB)。

用法: python3 Tools/slim_ipa_payload.py <Payload 里的 .app 路径>

build-105 实包构成 (压缩后): PrebuiltUserData.zip 80.3MiB
(其中 rime_ice.table.bin 顶层+build/ 两份各 29.2MiB,
cn_dicts 源词典 14.9MiB), gram 31.3MiB, rime-ice.zip
17.0MiB (源词典又一份), 散文件词典 14.8MiB (第三份),
SharedSupport.zip 3.1MiB (essay.txt 占 2.5MiB), 二进制 8.2MiB。

本脚本在打包前对 Payload 里的 .app 做:
1. 删散文件大词典 (8105/base/ext/others/tencent.dict.yaml,
   DictRecalibrationCleanup 的迁移源; 全新安装的预部署
   table.bin 已是重校准权重, 已装设备也早已迁移完, 源文件
   缺失时该清理自动跳过)。hamster_supplemental 小词典保留
   (SupplementalDictionary.ensureFiles 要从包里拷)。
2. 删 rime-ice.zip (源词典整包)。重置/首次启动回退改解
   PrebuiltUserData.zip (见 FileManager+.swift
   initSandboxUserDataDirectory), 部署器走 librime
   source-less 路径复用 table.bin。
3. 重写 PrebuiltUserData.zip, 只留运行时需要的:
   - build/ 下编译产物: rime_ice/melt_eng/radical_pinyin/
     hamster_supplemental 的 table/prism/reverse.bin +
     rime_ice/t9/hamster_supplemental 的编译后 schema.yaml
     + build/default.yaml。引擎 staging_dir 就是
     user_data_dir/build, 顶层同名 .bin 是 CI 拷的副本,
     全删 (table.bin 一份就省 29.2MiB)。
   - 配置源文件: default.yaml, default.custom.yaml,
     rime_ice/t9/hamster_supplemental 的 schema.yaml 与
     custom.yaml, symbols_v.yaml 等 (部署时 config 编译
     依赖 + 补丁落点)。
   - lua/ (含 lunar.db), opencc/, custom_phrase*.txt。
   删掉: cn_dicts/, en_dicts/, radical_pinyin.dict.yaml
   等源词典文本, 以及 rime_ice.dict.yaml / melt_eng.dict.yaml
   词典头——头必须一起删: 头在、import 的源文件不在时
   dict_compiler 直接报错; 头不在时它走 source-less 路径
   复用现有 table.bin, prism 还能由 table 音节表重建
   (模糊音切换靠这个)。reverse.bin 必须留: 缺失或
   checksum 对不上会触发 rebuild_table, source-less 下
   会拿空词典重编把 table 毁掉。
   double_pinyin* / melt_eng / radical_pinyin 作为可选
   方案删掉 (布局只驱动 rime_ice/t9, Rime 设置已删;
   melt_eng/radical_pinyin 的词典 bins 保留, rime_ice
   方案的英文/反查翻译器要用), others/ .github/ 等
   上游杂项删掉。default.custom.yaml / build/default.yaml /
   default.yaml 的 schema_list 同步收窄到保留的三个方案,
   免得部署/switcher 去加载不存在的方案。
4. 重写 SharedSupport.zip 删 essay.txt: 预置词频表只在
   词典头 use_preset_vocabulary 时才读, 自带词典没有一个
   开这个, 纯占 2.5MiB。

重写 zip 时保留每个条目的原始 mtime: build/*.schema.yaml
的 __build_info 记录了依赖文件 mtime, 改了会让首次部署
误判配置过期 (不致命但失去预部署意义)。
任一必需条目缺失直接退出非零, 不出残包。
"""

import base64
import io
import json
import pathlib
import re
import sys
import zipfile

KEEP_SCHEMAS = ["hamster_supplemental", "rime_ice", "t9"]

# 预部署包里必须存在的运行时文件 (删过头立刻失败)。
REQUIRED_PREBUILT = [
    "build/rime_ice.table.bin",
    "build/rime_ice.prism.bin",
    "build/rime_ice.reverse.bin",
    "build/rime_ice.schema.yaml",
    "build/t9.prism.bin",
    "build/t9.schema.yaml",
    "build/default.yaml",
    "build/melt_eng.table.bin",
    "build/melt_eng.prism.bin",
    "build/radical_pinyin.table.bin",
    "build/radical_pinyin.prism.bin",
    "build/hamster_supplemental.table.bin",
    "default.yaml",
    "default.custom.yaml",
    "rime_ice.schema.yaml",
    "rime_ice.custom.yaml",
    "t9.schema.yaml",
    "t9.custom.yaml",
    "hamster_supplemental.schema.yaml",
    "hamster_supplemental.dict.yaml",
    "custom_phrase.txt",
    "custom_phrase_t9.txt",
    "symbols_v.yaml",
]

DROP_PREFIXES = ("cn_dicts/", "en_dicts/", "others/", ".github/")
DROP_FILES = {
    # 源词典头: 与源文件一起删, 部署才走 source-less 复用路径。
    "rime_ice.dict.yaml",
    "melt_eng.dict.yaml",
    "radical_pinyin.dict.yaml",
    # 不再作为可选方案下发 (词典 bins 保留)。
    "melt_eng.schema.yaml",
    "radical_pinyin.schema.yaml",
    "build/melt_eng.schema.yaml",
    "build/radical_pinyin.schema.yaml",
    # 上游仓库杂项, 运行时用不到。
    "README.md",
    "LICENSE",
    "AGENTS.md",
    ".gitignore",
    "recipe.toml",
    "recipe.yaml",
    "squirrel.yaml",
    "weasel.yaml",
}
SCHEMA_LIST_FILES = {"default.custom.yaml", "build/default.yaml", "default.yaml"}


def keep_prebuilt(name):
    if name.startswith(DROP_PREFIXES):
        return False
    if name in DROP_FILES:
        return False
    if name.rsplit("/", 1)[-1].startswith("double_pinyin"):
        return False
    # 顶层 .bin 是 build/ 编译产物的副本, 引擎只读 build/。
    if "/" not in name and name.endswith(".bin"):
        return False
    # 非主词典的 reverse.bin: 反查只用 rime_ice.reverse
    # (必须留, 见文件头), melt_eng/radical/supplemental
    # 的反查表运行时不用, 删掉省包体积 (build-217)。
    if name in (
        "build/melt_eng.reverse.bin",
        "build/radical_pinyin.reverse.bin",
        "build/hamster_supplemental.reverse.bin",
    ):
        return False
    return True


def rewrite_schema_list(text):
    """把 yaml 里 schema_list 的条目收窄到 KEEP_SCHEMAS, 其余原样。"""
    lines = text.splitlines()
    out = []
    i = 0
    while i < len(lines):
        match = re.match(r"^(\s*)schema_list:\s*$", lines[i])
        if not match:
            out.append(lines[i])
            i += 1
            continue
        indent = match.group(1)
        out.append(lines[i])
        out.extend(f"{indent}  - schema: {schema}" for schema in KEEP_SCHEMAS)
        i += 1
        # 跳过旧条目: 比 schema_list 缩进更深的行, 以及夹在
        # 条目之间的注释/空行 (注释后若跟的是同级键则不跳)。
        while i < len(lines):
            line = lines[i]
            if line.strip() == "" or line.lstrip().startswith("#"):
                j = i
                while j < len(lines) and (
                    lines[j].strip() == "" or lines[j].lstrip().startswith("#")
                ):
                    j += 1
                if j >= len(lines) or len(lines[j]) - len(lines[j].lstrip()) <= len(indent):
                    break
                i = j
                continue
            if len(line) - len(line.lstrip()) > len(indent):
                i += 1
                continue
            break
    return "\n".join(out) + "\n"


def rewrite_zip(path, keep_fn, rewrite_schema_lists=False):
    """按 keep_fn 过滤条目重写 zip (deflate-9, 保留条目 mtime/权限)。"""
    before = path.stat().st_size
    with zipfile.ZipFile(path) as zin:
        entries = [(info, zin.read(info.filename)) for info in zin.infolist()]
    buf = io.BytesIO()
    kept = []
    with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as zout:
        for info, content in entries:
            if not keep_fn(info.filename):
                continue
            if rewrite_schema_lists and info.filename in SCHEMA_LIST_FILES:
                content = rewrite_schema_list(content.decode("utf-8")).encode("utf-8")
            new_info = zipfile.ZipInfo(info.filename, date_time=info.date_time)
            new_info.compress_type = zipfile.ZIP_DEFLATED
            new_info.external_attr = info.external_attr
            zout.writestr(new_info, content)
            kept.append(info.filename)
    path.write_bytes(buf.getvalue())
    print(
        f"slim: {path.name} {before / 1e6:.2f}MB -> {len(buf.getvalue()) / 1e6:.2f}MB "
        f"(kept {len(kept)}/{len(entries)} entries)"
    )
    return kept



def decode_tier_hashes(text):
    """tier_*.txt (base64 delta-varint) -> 排序 hash 列表。"""
    b64 = "".join(
        line.strip() for line in text.splitlines()
        if not line.startswith("#"))
    data = base64.b64decode(b64)
    hashes = []
    current = acc = shift = 0
    for byte in data:
        acc |= (byte & 0x7F) << shift
        if byte & 0x80:
            shift += 7
        else:
            current = (current + acc) & 0xFFFFFFFF
            hashes.append(current)
            acc = shift = 0
    return hashes


def rice_encode(hashes, shift=0):
    """排序 hash 的 delta 做 Rice 编码: 头 count(u32le)+k(u8)
    +shift(u8), 位流 MSB-first, 每 delta = 商一元码 (q 个 1
    + 0) + k 位余数。shift>0 时先把 hash 右移截断再去重
    (C 表 shift=4 即 28 位: 1.73MB -> 1.22MB, 代价是非 C
    词约 0.38% 误判 C 被沉底, 学过词豁免; 为守 80MB
    上限的取舍, 见 build-216/217 体积记录)。
    Swift 解码见 RareCharFilter.DictTierIndex.decodeRice。"""
    if shift:
        hashes = sorted({h >> shift for h in hashes})
    deltas = []
    prev = 0
    for h in hashes:
        deltas.append(h - prev)
        prev = h
    best = None
    for k in range(5, 15):
        bits = sum((d >> k) + 1 + k for d in deltas)
        if best is None or bits < best[0]:
            best = (bits, k)
    k = best[1]
    out = bytearray()
    out += len(hashes).to_bytes(4, "little")
    out.append(k)
    out.append(shift)
    acc = 0
    acc_bits = 0

    def push(value, count):
        nonlocal acc, acc_bits
        acc = (acc << count) | value
        acc_bits += count
        while acc_bits >= 8:
            acc_bits -= 8
            out.append((acc >> acc_bits) & 0xFF)
        acc &= (1 << acc_bits) - 1 if acc_bits else 0

    for d in deltas:
        q = d >> k
        # 一元码分块写, 防 q 大时单次 push 位数过长。
        while q >= 16:
            push(0xFFFF, 16)
            q -= 16
        if q:
            push((1 << q) - 1, q)
        push(0, 1)
        push(d & ((1 << k) - 1), k)
    if acc_bits:
        out.append((acc << (8 - acc_bits)) & 0xFF)
    return bytes(out)


def rice_decode(data):
    """rice_encode 的逆操作, 打包时自验往返一致才出厂。"""
    count = int.from_bytes(data[:4], "little")
    k = data[4]
    hashes = []
    current = 0
    bit_pos = 0
    total_bits = (len(data) - 6) * 8

    def next_bit():
        nonlocal bit_pos
        if bit_pos >= total_bits:
            raise ValueError("rice stream truncated")
        byte = data[6 + bit_pos // 8]
        bit = (byte >> (7 - bit_pos % 8)) & 1
        bit_pos += 1
        return bit

    for _ in range(count):
        q = 0
        while next_bit() == 1:
            q += 1
        rem = 0
        for _ in range(k):
            rem = (rem << 1) | next_bit()
        current = (current + (q << k) + rem) & 0xFFFFFFFF
        hashes.append(current)
    return hashes


def slim_tier_resources(app):
    """词库分级表只留键盘扩展一份 (build-215 IPA 83.3MB 超
    80MB 上限: SPM 资源 bundle 在主 App 与键盘 appex 各一份,
    tier 文本表两份压缩后约 4.1MB)。主 App 不读分级表
    (预览键盘 fail-open), 删主 App 副本; appex 的 C 表
    转 Rice 编码、D 表转原始 varint 二进制, 删文本版。
    找不到 appex 副本时保留主 App 一份转换版并告警,
    不出无分级表的包冒充正常。"""
    names = ["tier_a_hashes.txt", "tier_high_hashes.txt",
             "tier_c_hashes.txt", "tier_d_hashes.txt",
             "tier_exceptions.txt"]
    found = {name: sorted(app.rglob(name)) for name in names}
    if not any(found.values()):
        print("slim: no tier resources found, skip")
        return
    for name, paths in found.items():
        appex = [p for p in paths
                 if "PlugIns" in p.parts
                 and any(part.endswith(".appex") for part in p.parts)]
        keep = appex[:1] if appex else paths[:1]
        if paths and not appex:
            print(f"slim: WARNING no appex copy of {name}, "
                  f"keeping {keep[0]} (keyboard tier fail-open)")
        for path in paths:
            if path in keep:
                continue
            print(f"slim: remove duplicate {path.relative_to(app)} "
                  f"({path.stat().st_size / 1e6:.2f}MB)")
            path.unlink()
        if not keep:
            continue
        target = keep[0]
        if name == "tier_c_hashes.txt":
            hashes = decode_tier_hashes(
                target.read_text(encoding="utf-8"))
            encoded = rice_encode(hashes, shift=4)
            if rice_decode(encoded) != sorted(
                    {h >> 4 for h in hashes}):
                sys.exit("ERROR: tier rice roundtrip mismatch")
            out = target.with_suffix(".rice")
            out.write_bytes(encoded)
            print(f"slim: {name} {target.stat().st_size / 1e6:.2f}MB"
                  f" -> {out.name} {len(encoded) / 1e6:.2f}MB "
                  f"({len(hashes)} hashes)")
            target.unlink()
        elif name == "tier_d_hashes.txt":
            text = target.read_text(encoding="utf-8")
            b64 = "".join(
                line.strip() for line in text.splitlines()
                if not line.startswith("#"))
            raw = base64.b64decode(b64)
            out = target.with_suffix(".bin")
            out.write_bytes(raw)
            print(f"slim: {name} {target.stat().st_size / 1e6:.2f}MB"
                  f" -> {out.name} {len(raw) / 1e6:.2f}MB")
            target.unlink()


def main():
    if len(sys.argv) != 2:
        sys.exit("usage: slim_ipa_payload.py <path to .app>")
    app = pathlib.Path(sys.argv[1])
    shared = app / "SharedSupport"
    if not shared.is_dir():
        sys.exit(f"ERROR: {shared} not found, cannot slim")

    print("::notice title=slim-stage::start")
    # 1. 散文件大词典 + rime-ice.zip 整包删除。
    for name in [
        "8105.dict.yaml",
        "base.dict.yaml",
        "ext.dict.yaml",
        "others.dict.yaml",
        "tencent.dict.yaml",
        "rime-ice.zip",
    ]:
        target = shared / name
        if target.exists():
            print(f"slim: remove {name} ({target.stat().st_size / 1e6:.2f}MB)")
            target.unlink()

    # 2. 预部署包: 强制存在且含编译产物, 缺了直接失败
    #    (源词典已删, 没有预部署全新安装就没词典可用)。
    prebuilt = shared / "PrebuiltUserData.zip"
    if not prebuilt.exists():
        sys.exit("ERROR: PrebuiltUserData.zip missing from app bundle")
    with zipfile.ZipFile(prebuilt) as zin:
        names = set(zin.namelist())
    missing = [name for name in REQUIRED_PREBUILT if name not in names]
    if missing:
        sys.exit(f"ERROR: PrebuiltUserData.zip missing required entries: {missing}")
    kept = rewrite_zip(prebuilt, keep_prebuilt, rewrite_schema_lists=True)
    missing = [name for name in REQUIRED_PREBUILT if name not in kept]
    if missing:
        sys.exit(f"ERROR: slimming dropped required entries: {missing}")
    leftovers = [
        name
        for name in kept
        if name.startswith(("cn_dicts/", "en_dicts/"))
        or name in ("rime_ice.dict.yaml", "melt_eng.dict.yaml", "radical_pinyin.dict.yaml")
    ]
    if leftovers:
        sys.exit(f"ERROR: source dict texts still in PrebuiltUserData.zip: {leftovers}")

    print("::notice title=slim-stage::prebuilt-done")
    # 3. 词库分级表: 只留键盘扩展一份 + Rice/二进制编码。
    slim_tier_resources(app)
    print("::notice title=slim-stage::tier-done")

    # 4. SharedSupport.zip: 删没人读的 essay.txt 与
    #    opencc 繁体变体转换表 (只留简转繁 s2t 的 ST*
    #    与 emoji; t2s/TW/HK/JP 变体本机不用, build-217
    #    为守 80MB 上限删, 切繁体变体将无转换表)。
    shared_zip = shared / "SharedSupport.zip"
    if shared_zip.exists():
        def keep_shared(name):
            if name == "essay.txt":
                return False
            if name.startswith("opencc/"):
                base = name.rsplit("/", 1)[-1]
                if re.match(
                        r"(t2s|t2tw|t2hk|t2jp|jp2t|hk2s|tw2s|"
                        r"tw2sp|s2tw|s2hk|s2twp)(\.|$)", base):
                    return False
                if re.match(r"(TS|TW|HK|JP).*\.ocd2$", base):
                    return False
            return True
        rewrite_zip(shared_zip, keep_shared)

    print("::notice title=slim-stage::shared-done")
    # 5. 主 App 副本的键盘资源 Assets.car 删除 (键盘
    #    appex 副本保留; 主 App 预览键盘颜色/图标回退
    #    默认, bundle 本身保留防 Bundle.module 崩溃)。
    for assets in sorted(app.rglob("Assets.car")):
        if "PlugIns" in assets.parts:
            continue
        if any("HamsterKeyboardKit" in part
               for part in assets.parts):
            print(f"slim: remove {assets.relative_to(app)} "
                  f"({assets.stat().st_size / 1e6:.2f}MB)")
            assets.unlink()

    # 6. 候选质量数据集 JSON 压缩空白 (build-248 超 80MB
    #    上限 6.6KB; 用户已放宽到不超几百 MB 即可, workflow
    #    上限待改 90MB 前先靠这里守住, 内容不变只去空白)。
    for name in ("candidate_quality_dataset.json",
                 "candidate_quality_dataset_full.json"):
        for target in sorted(app.rglob(name)):
            data = json.loads(target.read_text(encoding="utf-8"))
            compact = json.dumps(data, ensure_ascii=False,
                                 separators=(",", ":")).encode("utf-8")
            if len(compact) < target.stat().st_size:
                print(f"slim: minify {target.relative_to(app)} "
                      f"{target.stat().st_size} -> {len(compact)}")
                target.write_bytes(compact)

    # 最大文件 annotation: 超限时 run 页面直接能看到
    # 包构成, 不用再猜下一刀砍哪。
    largest = sorted(
        (p for p in app.rglob("*") if p.is_file()),
        key=lambda p: p.stat().st_size, reverse=True)[:20]
    lines = [
        f"{p.stat().st_size} {p.relative_to(app)}"
        for p in largest]
    print("::warning title=payload-top::"
          + "%0A".join(
              line.replace("%", "%25") for line in lines))

    print("slim: done")


if __name__ == "__main__":
    try:
        main()
    except BaseException:
        import traceback
        detail = traceback.format_exc()[-3000:]
        print("::error title=slim::"
              + detail.replace("%", "%25")
                      .replace("\r", "%0D")
                      .replace("\n", "%0A"))
        raise
