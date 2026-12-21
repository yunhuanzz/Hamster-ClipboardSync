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

import io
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
    "build/melt_eng.reverse.bin",
    "build/radical_pinyin.table.bin",
    "build/radical_pinyin.prism.bin",
    "build/radical_pinyin.reverse.bin",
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


def main():
    if len(sys.argv) != 2:
        sys.exit("usage: slim_ipa_payload.py <path to .app>")
    app = pathlib.Path(sys.argv[1])
    shared = app / "SharedSupport"
    if not shared.is_dir():
        sys.exit(f"ERROR: {shared} not found, cannot slim")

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

    # 3. SharedSupport.zip: 删没人读的 essay.txt。
    shared_zip = shared / "SharedSupport.zip"
    if shared_zip.exists():
        rewrite_zip(shared_zip, lambda name: name != "essay.txt")

    print("slim: done")


if __name__ == "__main__":
    main()
