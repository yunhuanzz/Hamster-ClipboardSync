#!/usr/bin/env bash
# encoding: utf-8
set -e

# 词库模式开关：默认使用 Wave 1 / PR-5 Core+Fallback 双层精校词库（彻底剔除 tencent.dict.yaml）。
# 传入 --legacy-dict 或设置 QIZI_LEGACY_DICT=1 可一键回滚至旧版五表合并词库。
QIZI_LEGACY_DICT="${QIZI_LEGACY_DICT:-0}"
for _arg in "$@"; do
  case "$_arg" in
    --legacy-dict)
      QIZI_LEGACY_DICT=1
      ;;
    *)
      echo "ERROR: unknown argument '$_arg' (supported: --legacy-dict)" >&2
      exit 2
      ;;
  esac
done
export QIZI_LEGACY_DICT

# 输入方案临时目录
if [[ -z "${CI_PRIMARY_REPOSITORY_PATH}" ]]; then
  CI_PRIMARY_REPOSITORY_PATH="$PWD"
  WORK=`pwd`
else
  CI_PRIMARY_REPOSITORY_PATH="${CI_PRIMARY_REPOSITORY_PATH}"
  WORK="${CI_PRIMARY_REPOSITORY_PATH}"
fi

# 如果方案存在就不再执行
# if [[  -f Resources/SharedSupport/SharedSupport.zip ]]
# then
#   exit 0
# fi

# 下载已编译过的rimelib
rime_version=1.8.5
rime_git_hash=08dd95f
if [[ ! -d .deps ]] 
then
  rime_archive="rime-${rime_git_hash}-macOS.tar.bz2"
  rime_download_url="https://github.com/rime/librime/releases/download/${rime_version}/${rime_archive}"

  rime_deps_archive="rime-deps-${rime_git_hash}-macOS.tar.bz2"
  rime_deps_download_url="https://github.com/rime/librime/releases/download/${rime_version}/${rime_deps_archive}"

  rm -rf .deps && mkdir -p .deps && (
      cd .deps
      [ -z "${no_download}" ] && curl -LO "${rime_download_url}"
      tar --bzip2 -xf "${rime_archive}"
      [ -z "${no_download}" ] && curl -LO "${rime_deps_download_url}"
      tar --bzip2 -xf "${rime_deps_archive}"
  )
fi



OUTPUT="$CI_PRIMARY_REPOSITORY_PATH/.tmp"
DST_PATH="$OUTPUT/SharedSupport"
rm -rf .plum $OUTPUT
mkdir -p $DST_PATH/opencc
cp -r .deps/share/opencc $DST_PATH

git clone --depth 1 https://github.com/rime/plum.git $OUTPUT/.plum

for package in prelude rime-essay; do
  bash $OUTPUT/.plum/scripts/install-packages.sh "${package}" $DST_PATH
done

# 绘文字
# 方案来源: https://github.com/rime/rime-emoji
rime_emoji_version="15.0"
rime_emoji_archive="rime-emoji-${rime_emoji_version}.zip"
rime_emoji_download_url="https://github.com/rime/rime-emoji/archive/refs/tags/${rime_emoji_version}.zip"
rm -rf $OUTPUT/.emoji && mkdir -p $OUTPUT/.emoji && (
    cd $OUTPUT/.emoji
    [ -z "${no_download}" ] && curl -Lo "${rime_emoji_archive}" "${rime_emoji_download_url}"
    unzip "${rime_emoji_archive}" -d .
    rm -rf ${rime_emoji_archive}
    cd rime-emoji-${rime_emoji_version}
    for target in category word; do
      ${WORK}/.deps/bin/opencc -c ${WORK}/.deps/share/opencc/t2s.json -i opencc/emoji_${target}.txt > ${target}.txt
      # workaround for rime/rime-emoji#48
      # macOS sed 和 GNU sed 不同，见 https://stackoverflow.com/a/4247319/6676742
      sed -i'.original' -e 's/鼔/鼓/g' ${target}.txt
      cat ${target}.txt opencc/emoji_${target}.txt | awk '!seen[$1]++' > ../emoji_${target}.txt
    done
  ) && \
cp ${OUTPUT}/.emoji/emoji_*.txt ${DST_PATH}/opencc/ && \
cp ${OUTPUT}/.emoji/rime-emoji-${rime_emoji_version}/opencc/emoji.json ${DST_PATH}/opencc/

# 整理 DST_PATH 输入方案文件, 生成最终版版本default.yaml
pushd "${DST_PATH}" > /dev/null

# 通过 schema_list.yaml 内容 改写 default.yaml 中 scheme_list 中内容
echo '' > schema_list.yaml
sed '{
  s/^config_version: \(["]*\)\([0-9.]*\)\(["]*\)$/config_version: \1\2.minimal\3/
  /- schema:/d
  /^schema_list:$/r schema_list.yaml
}' default.yaml > default.yaml.min
rm schema_list.yaml
mv default.yaml.min default.yaml

popd > /dev/null

# SharedSupport
mkdir -p $CI_PRIMARY_REPOSITORY_PATH/Resources/SharedSupport
(
  cp $CI_PRIMARY_REPOSITORY_PATH/Resources/SharedSupport/hamster.yaml $DST_PATH
  cd $DST_PATH/
  zip -r SharedSupport.zip *
) && cp $DST_PATH/SharedSupport.zip $CI_PRIMARY_REPOSITORY_PATH/Resources/SharedSupport/

# 内置方案雾凇
input_scheme_name=rime-ice

rm -rf $OUTPUT/.$input_scheme_name && \
  git clone --depth 1 https://github.com/iDvel/$input_scheme_name $OUTPUT/.$input_scheme_name && (
    cd $OUTPUT/.$input_scheme_name
    # 提前编译
    # export DYLD_FALLBACK_LIBRARY_PATH=$DYLD_FALLBACK_LIBRARY_PATH:$WORK/.deps/dist/lib
    # $WORK/.deps/dist/bin/rime_deployer --build .
    # 把 t9 方案里两条“缩短音节”的 derive 规则换成永不匹配的占位规则
    # (2026-11-29, 方向 3):
    # hou→ho / dong→do 与 ong→on 会让“最后的记忆”这类长词靠派生拼写
    # 挤进九宫格候选 (见 candidate-quality-r18 调查报告 §6 实验 2)。
    # 为什么是替换不是删除: 删行会把 speller/algebra 从 20 条减到 18 条,
    # t9.custom.yaml 里 @before 12..87 的首字母规则插入点跟着错位,
    # 落在 [abc]→2、[def]→3 之后, 先把音节绞坏 (hao→h2o), 首字母规则
    # 再也匹配不上 (模糊音删除后暴露, #64; 联合验证报告见
    # candidate-quality-r18/joint-verify-and-patch.md)。占位规则
    # (zzz/qqq 不是合法音节, 永不匹配) 保持 algebra 20 条, 插入点不错位。
    # 只换这两行, 其余 abbrev/derive 规则不动; 上游改了规则文本时这里
    # 只警告不失败 (免得上游一改就断构建), 但替换失效或 algebra 条数
    # 不对时直接失败, 免得脏包出厂。已装设备的旧文件由运行时的
    # T9DeriveRulesCleanup 在部署时换 (zip 只在首次运行/重置时才解压,
    # 老用户升级收不到)。
    _t9_replace_rule() {
      # $1=旧规则 (不含 "- " 前缀) $2=占位规则 (不含 "- " 前缀)。
      # 整行精确匹配 (去前导空格后比对), 替换后保留原缩进。
      local _old="$1" _new="$2"
      if ! grep -q -F -- "$_old" t9.schema.yaml; then
        echo "WARNING: t9.schema.yaml 里找不到 $_old, 上游可能改了规则, 跳过" >&2
        return 0
      fi
      awk -v old="- $_old" -v new="- $_new" '
        { t = $0; sub(/^ +/, "", t)
          if (t == old) { print substr($0, 1, length($0) - length(t)) new; next }
          print }' t9.schema.yaml > t9.schema.yaml.tmp && mv t9.schema.yaml.tmp t9.schema.yaml
      if grep -q -F -- "$_old" t9.schema.yaml; then
        echo "ERROR: t9.schema.yaml 里 $_old 没有替换干净" >&2
        return 1
      fi
      if ! grep -q -F -- "$_new" t9.schema.yaml; then
        echo "ERROR: t9.schema.yaml 里占位规则 $_new 没有写进去" >&2
        return 1
      fi
    }
    _t9_replace_rule 'derive/([dtngkhrzcs])o(u|ng)$/$1o/' 'derive/^zzz$/zzz/'
    _t9_replace_rule 'derive/ong$/on/' 'derive/^qqq$/qqq/'
    # algebra 条数校验: 必须是 20 条, 否则 @before 12..87 首字母规则
    # 插入点错位 (见上)。上游增删规则时这里会失败, 届时须重新核对插入点。
    _algebra_count=$(awk '/^  algebra:/{f=1;next} f&&/^  [a-z_]/{f=0} f&&/^    - /{n++} END{print n+0}' t9.schema.yaml)
    if [[ "$_algebra_count" != "20" ]]; then
      echo "ERROR: t9.schema.yaml 的 speller/algebra 应为 20 条 (当前 $_algebra_count 条)" >&2
      exit 1
    fi
    # Wave 1 / PR-5: 默认编译 Core+Fallback 双层精校词库（彻底剔除 tencent.dict.yaml）；
    # 传入 --legacy-dict 或 QIZI_LEGACY_DICT=1 可一键回滚至旧版五表词典。
    if [[ "${QIZI_LEGACY_DICT}" == "1" ]]; then
      echo "==> [dict] QIZI_LEGACY_DICT=1: using legacy 5-table cn_dicts (8105+base+ext+others+tencent)"
      for _dict in 8105 base ext others tencent; do
        _src="$CI_PRIMARY_REPOSITORY_PATH/Resources/SharedSupport/${_dict}.dict.yaml"
        if [[ ! -f "$_src" ]]; then
          echo "ERROR: 缺少重校准词典表 $_src" >&2
          exit 1
        fi
        cp "$_src" "cn_dicts/${_dict}.dict.yaml"
      done
    else
      echo "==> [dict] Building Qizi Core+Fallback dual-layer dicts (excluding tencent.dict.yaml)..."
      _qizi_dicts_out="$OUTPUT/qizi-dicts"
      python3 "$CI_PRIMARY_REPOSITORY_PATH/Tools/dict-builder/build_qizi_dicts.py" \
        --source-dir "$CI_PRIMARY_REPOSITORY_PATH/Resources/SharedSupport" \
        --out-dir "$_qizi_dicts_out"
      rm -f cn_dicts/8105.dict.yaml cn_dicts/base.dict.yaml cn_dicts/ext.dict.yaml \
            cn_dicts/others.dict.yaml cn_dicts/tencent.dict.yaml cn_dicts/41448.dict.yaml
      cp "$_qizi_dicts_out/cn_dicts/qizi_core.dict.yaml" cn_dicts/qizi_core.dict.yaml
      cp "$_qizi_dicts_out/cn_dicts/qizi_fallback.dict.yaml" cn_dicts/qizi_fallback.dict.yaml
      cp "$_qizi_dicts_out/rime_ice.dict.yaml" rime_ice.dict.yaml
      if [[ -f cn_dicts/tencent.dict.yaml ]]; then
        echo "ERROR: tencent.dict.yaml must not be present in Core+Fallback build" >&2
        exit 1
      fi
    fi
    # 上游 custom_phrase.txt 自带示例条目 (噷/呣/Amazon/…,
    # build-100 反馈: 全新安装个人词库/我的词组里一堆默认词)。
    # 写成空表头再打包, 全新安装为空; 已装设备残留由运行时
    # migrateCustomPhrasesRemoveUpstreamSamplesIfNeeded 清理。
    printf '# Rime table\n#@/db_name custom_phrase.txt\n#@/db_type tabledb\n' > custom_phrase.txt
    printf '# Rime table\n#@/db_name custom_phrase_t9.txt\n#@/db_type tabledb\n' > custom_phrase_t9.txt
    zip -r $input_scheme_name.zip ./*
  ) && \
  cp -R $OUTPUT/.$input_scheme_name/*.zip $CI_PRIMARY_REPOSITORY_PATH/Resources/SharedSupport/


# 本地语言模型 (h7 版, Step 5 覆盖重建): hamster-chat-zh-hans.gram
# (shipped 条目不动 + 覆盖填充, 38,461,484 字节约 36.7MiB;
# build-73 参数下 813 例失败 30, 零破坏)。
# .gz 随仓库 vendored 在 Resources/SharedSupport/ (进 git), 构建时优先
# 用 vendored .gz 解压校验; 缺失时才从 Release 下载同名资产。
# 解压后的 .gram 不进 git (见 .gitignore), 以散文件放进
# Resources/SharedSupport/ (不在 SharedSupport.zip 里, 原因同上: zip
# 只在首次运行/重置时才解压)。
# 运行时 deployment()/syncRime() 会把它拷进沙盒 SharedSupport, 再同步到 App Group。
gram_file="hamster-chat-zh-hans.gram"
gram_sha256="e9cfa86e5862af2634b17992bcd43301d36f320d4bf9202ed0278569f7840b5a"
gram_gz_url="https://github.com/yunhuanzz/Hamster-ClipboardSync/releases/download/gram-v1/hamster-chat-zh-hans.gram.gz"
gram_gz_sha256="6a2a32c767dac26762df9e7b570d5d49ce67e6d63494c2b4d16032b7587041f0"
gram_dst="$CI_PRIMARY_REPOSITORY_PATH/Resources/SharedSupport/${gram_file}"
gram_actual_sha256=""
if [[ -f "$gram_dst" ]]; then
  gram_actual_sha256="$(shasum -a 256 "$gram_dst" | awk '{print $1}')"
fi
if [[ "$gram_actual_sha256" != "$gram_sha256" ]]; then
  gram_gz_dst="${gram_dst}.gz"
  if [[ ! -f "$gram_gz_dst" ]]; then
    [ -z "${no_download}" ] && curl -L -o "$gram_gz_dst" "$gram_gz_url"
  fi
  gram_gz_actual_sha256="$(shasum -a 256 "$gram_gz_dst" 2>/dev/null | awk '{print $1}')" || gram_gz_actual_sha256=""
  if [[ "$gram_gz_actual_sha256" != "$gram_gz_sha256" ]]; then
    echo "ERROR: ${gram_file}.gz SHA256 mismatch (got $gram_gz_actual_sha256, want $gram_gz_sha256)" >&2
    exit 1
  fi
  gunzip -c "$gram_gz_dst" > "$gram_dst"
  gram_actual_sha256="$(shasum -a 256 "$gram_dst" 2>/dev/null | awk '{print $1}')" || gram_actual_sha256=""
fi
if [[ "$gram_actual_sha256" != "$gram_sha256" ]]; then
  echo "ERROR: $gram_file SHA256 mismatch (got $gram_actual_sha256, want $gram_sha256)" >&2
  exit 1
fi


# 预部署用户数据 (build-100 反馈: 去掉首次启动部署等待)。
# 用 macOS librime deployer 在 CI 里把全部方案预编译好
# (build/*.yaml + prism/table/reverse bin), 打成
# PrebuiltUserData.zip 随包下发; 首次启动直接解压到沙盒 +
# App Group, 键盘立刻可用, 不再现场编译。
#
# 本段强制 (build-105 反馈 IPA 瘦身): 打包阶段会把源词典
# 文本从安装包删掉 (Tools/slim_ipa_payload.py), 没有预部署
# table/prism 全新安装就没有词典可用, 回退后台部署也编不
# 出来。所以本段失败直接失败整个构建, 不再放占位空 zip
# 继续出包。整段输出捕获到 $OUTPUT/prebuilt.log, 失败时把
# 末尾 ~30 行转义后发 ::error title=prebuilt:: annotation
# 到 run 页面 (CI 日志拿不到时也能定位, build-101/102 教训)。
#
# 补丁文件 (rime_ice.custom.yaml / t9.custom.yaml) 必须与运行时
# deployment() 打出来的一致, 否则 librime checksum 对不上、
# 首次手动部署会重编 (不致命但失去预部署意义)。补丁行直接从
# Swift 源码抽取 (LanguageModel / SupplementalDictionary /
# T9SyllableInitials 的字面量数组 + marker), 条数断言防漂移:
# Swift 侧改了条数这里立刻失败, 提醒同步核对。
prebuilt_user="$OUTPUT/prebuilt-user"
prebuilt_log="$OUTPUT/prebuilt.log"
prebuilt_zip_dst="$CI_PRIMARY_REPOSITORY_PATH/Resources/SharedSupport/PrebuiltUserData.zip"
mkdir -p "$OUTPUT" "$(dirname "$prebuilt_zip_dst")"
# 先删旧包: 本段失败时不能把上次的陈旧 zip 当成本次产物出厂。
rm -f "$prebuilt_zip_dst"
# 整段跑在子 shell 里捕获输出。不能用 if/|| 条件上下文跑:
# 那样 errexit 在整个子 shell 内被抑制 (即使里面 set -e),
# 中途失败会继续往下跑、假装成功。set +e 后普通调用 +
# 手动取 $? 才能让子 shell 内的 set -e 真正生效 (已实测)。
set +e
(
set -e
prebuilt_user="$OUTPUT/prebuilt-user"
rm -rf "$prebuilt_user"
mkdir -p "$prebuilt_user"
cp -R "$OUTPUT/.$input_scheme_name/." "$prebuilt_user/"
rm -f "$prebuilt_user/$input_scheme_name.zip"
cp "$CI_PRIMARY_REPOSITORY_PATH/Resources/SharedSupport/hamster_supplemental.dict.yaml" "$prebuilt_user/"
cp "$CI_PRIMARY_REPOSITORY_PATH/Resources/SharedSupport/hamster_supplemental.schema.yaml" "$prebuilt_user/"
python3 - "$CI_PRIMARY_REPOSITORY_PATH" "$prebuilt_user" <<'PYEOF'
import pathlib, re, sys

repo = pathlib.Path(sys.argv[1])
user = pathlib.Path(sys.argv[2])
kit = repo / "Packages/HamsterKit/Sources/Rime"

def swift_array(path, name):
    text = path.read_text(encoding="utf-8")
    match = re.search(re.escape(name) + r"(?:: \[String\])? = \[(.*?)\n  \]", text, re.S)
    if not match:
        sys.exit(f"ERROR: cannot extract {name} from {path}")
    # 注释行里也有引号字符串, 先剥掉整行注释再抽字面量。
    body = "\n".join(
        line for line in match.group(1).splitlines()
        if not line.strip().startswith("//"))
    return re.findall(r'"((?:[^"\\]|\\.)*)"', body)

def swift_marker(path, name):
    text = path.read_text(encoding="utf-8")
    match = re.search(re.escape(name) + r' = "([^"]*)"', text)
    if not match:
        sys.exit(f"ERROR: cannot extract {name} from {path}")
    return match.group(1)

lm = kit / "LanguageModel.swift"
supp = kit / "SupplementalDictionary.swift"
t9init = kit / "T9SyllableInitials.swift"

lm_lines = swift_array(lm, "patchLines")
lm_t9_lines = swift_array(lm, "t9PatchLines")
supp_lines = swift_array(supp, "patchLines")
rules = swift_array(t9init, "rules")
# 条数断言: 与 Swift 侧当前值一致, 改了必须同步核对本段。
assert len(lm_lines) == 11, f"LanguageModel.patchLines count {len(lm_lines)} != 11"
assert len(lm_t9_lines) == 3, f"LanguageModel.t9PatchLines count {len(lm_t9_lines)} != 3"
assert len(supp_lines) == 6, f"SupplementalDictionary.patchLines count {len(supp_lines)} != 6"
assert len(rules) == 68, f"T9SyllableInitials.rules count {len(rules)} != 68"

lm_begin = swift_marker(lm, "beginMarker")
lm_end = swift_marker(lm, "endMarker")
supp_begin = swift_marker(supp, "beginMarker")
supp_end = swift_marker(supp, "endMarker")
t9_begin = swift_marker(t9init, "beginMarker")
t9_end = swift_marker(t9init, "endMarker")

def nested(begin, lines, end):
    return ["  " + begin] + ["  " + line for line in lines] + ["  " + end]

# rime_ice.custom.yaml: 运行时顺序 Supplemental 先写 full block,
# LanguageModel 再 nested 插到 patch: 下面。
rime_ice_custom = [supp_begin, "patch:"]
rime_ice_custom += nested(lm_begin, lm_lines, lm_end)
rime_ice_custom += ["  " + line for line in supp_lines]
rime_ice_custom += [supp_end, ""]
(user / "rime_ice.custom.yaml").write_text("\n".join(rime_ice_custom), encoding="utf-8")

# t9.custom.yaml: T9 首字母先写 full block, Supplemental 与
# LanguageModel 依次 nested 插到 patch: 下面 (后写的在上面)。
algebra = [f"speller/algebra/@before {i + 12:02d}: {rule}" for i, rule in enumerate(rules)]
t9_custom = [t9_begin, "patch:"]
t9_custom += nested(lm_begin, lm_lines + lm_t9_lines, lm_end)
t9_custom += nested(supp_begin, supp_lines, supp_end)
t9_custom += ["  " + line for line in algebra]
t9_custom += [t9_end, ""]
(user / "t9.custom.yaml").write_text("\n".join(t9_custom), encoding="utf-8")

# default.custom.yaml: schema_list 并入全部方案, 与运行时
# deployment() 的补齐逻辑一致 (每个存在方案都编好 prism)。
schemas = sorted(p.name[: -len(".schema.yaml")] for p in user.glob("*.schema.yaml"))
assert "rime_ice" in schemas and "t9" in schemas, f"schemas missing rime_ice/t9: {schemas}"
default_custom = ["patch:", "  schema_list:"] + [f"    - schema: {s}" for s in schemas] + [""]
(user / "default.custom.yaml").write_text("\n".join(default_custom), encoding="utf-8")
print(f"prebuilt custom.yaml written, schemas: {schemas}")
PYEOF

# build-101 在本段失败且日志不足以定位 (deployer 找不到 /
# deployer 非零退出 / 产物位置不对三种都长一个样)。下面每步
# 都打标记: deployer 在 .deps 任意层级找, 非零退出不直接
# set -e 死掉 (某个附带方案编失败时 rime_ice/t9 可能已编好),
# 先验产物再决定成败; 产物顶层与 build/ 两处都认 (两个历史
# 写法, 运行时 installPrebuiltUserData 查顶层 prism, 缺顶层
# 就从 build/ 补拷); 真缺产物时打印完整清单再失败。
echo "== prebuilt: locating rime_deployer under $WORK/.deps"
rime_deployer=""
for _candidate in "$WORK/.deps/bin/rime_deployer" "$WORK/.deps/dist/bin/rime_deployer"; do
  if [[ -f "$_candidate" ]]; then
    rime_deployer="$_candidate"
    break
  fi
done
if [[ -z "$rime_deployer" ]]; then
  rime_deployer="$(find "$WORK/.deps" -name rime_deployer -type f 2>/dev/null | head -1)"
fi
if [[ -z "$rime_deployer" ]]; then
  echo "ERROR: rime_deployer not found anywhere under .deps, cannot prebuild user data" >&2
  ls -la "$WORK/.deps" "$WORK/.deps/bin" "$WORK/.deps/dist/bin" >&2 || true
  exit 1
fi
chmod +x "$rime_deployer" || true
echo "== prebuilt: rime_deployer = $rime_deployer"
file "$rime_deployer" || true
if command -v otool > /dev/null 2>&1; then
  otool -L "$rime_deployer" || true
fi
_deployer_lib="$(dirname "$rime_deployer")/../lib"
echo "== prebuilt: running rime_deployer --build $prebuilt_user $DST_PATH"
_deployer_status=0
DYLD_LIBRARY_PATH="$WORK/.deps/lib:$WORK/.deps/dist/lib:$_deployer_lib:${DYLD_LIBRARY_PATH:-}" \
DYLD_FALLBACK_LIBRARY_PATH="$WORK/.deps/lib:$WORK/.deps/dist/lib:$_deployer_lib:${DYLD_FALLBACK_LIBRARY_PATH:-}" \
  "$rime_deployer" --build "$prebuilt_user" "$DST_PATH" || _deployer_status=$?
echo "== prebuilt: rime_deployer exit status = $_deployer_status"
# 注意: 没有 t9.table.bin, 也永远不会有 (CI 103 实证: build/
# 里有 rime_ice.prism/table + t9.prism.bin, 独缺 t9.table.bin,
# 本清单误把它列为必需导致预部署整段被判失败)。t9.schema.yaml
# 是 __include: rime_ice.schema.yaml:/ 后只覆盖 translator/prism: t9,
# translator/dictionary 仍是继承来的 rime_ice, 所以九宫格与
# 26 键共用同一份词典表 rime_ice.table.bin, 只各编一份 prism
# (rime_ice.prism.bin / t9.prism.bin)。运行时
# installPrebuiltUserData 也只校验两份顶层 prism。
for _bin in rime_ice.prism.bin t9.prism.bin rime_ice.table.bin; do
  if [[ ! -f "$prebuilt_user/$_bin" && -f "$prebuilt_user/build/$_bin" ]]; then
    echo "== prebuilt: $_bin only in build/, copying to top level"
    cp "$prebuilt_user/build/$_bin" "$prebuilt_user/$_bin"
  fi
done
_missing=""
for _required in rime_ice.prism.bin t9.prism.bin rime_ice.table.bin \
    build/rime_ice.schema.yaml build/t9.schema.yaml; do
  if [[ ! -f "$prebuilt_user/$_required" ]]; then
    _missing="$_missing $_required"
  fi
done
if [[ -n "$_missing" ]]; then
  echo "ERROR: prebuilt user data missing:$_missing (rime_deployer exit status $_deployer_status)" >&2
  echo "--- $prebuilt_user:" >&2
  ls -la "$prebuilt_user" >&2 || true
  echo "--- $prebuilt_user/build:" >&2
  ls -la "$prebuilt_user/build" >&2 || true
  exit 1
fi
if [[ "$_deployer_status" != "0" ]]; then
  echo "WARNING: rime_deployer exited $_deployer_status but rime_ice/t9 artifacts are complete, continuing" >&2
fi
echo "== prebuilt: rime_ice/t9 artifacts verified"
# installation.yaml/user.yaml 是 deployer 在 CI 机器上生成的
# (installation_id 等), 不能随包发给所有用户, 运行时引擎会
# 在本机重新生成。
rm -f "$prebuilt_user/installation.yaml" "$prebuilt_user/user.yaml"
(
  cd "$prebuilt_user"
  zip -r PrebuiltUserData.zip . -x '*/LOCK' '.git/*' > /dev/null
)
if [[ ! -s "$prebuilt_user/PrebuiltUserData.zip" ]]; then
  echo "ERROR: PrebuiltUserData.zip was not produced in $prebuilt_user" >&2
  ls -la "$prebuilt_user" >&2 || true
  exit 1
fi
zip -T "$prebuilt_user/PrebuiltUserData.zip" > /dev/null
cp "$prebuilt_user/PrebuiltUserData.zip" "$CI_PRIMARY_REPOSITORY_PATH/Resources/SharedSupport/"
echo "== prebuilt: PrebuiltUserData.zip produced"
ls -lh "$CI_PRIMARY_REPOSITORY_PATH/Resources/SharedSupport/PrebuiltUserData.zip"
) >"$prebuilt_log" 2>&1
prebuilt_status=$?
set -e
if [[ "$prebuilt_status" == "0" && ! -s "$prebuilt_zip_dst" ]]; then
  echo "ERROR: prebuilt segment exited 0 but $prebuilt_zip_dst is missing/empty" >>"$prebuilt_log"
  prebuilt_status=1
fi
# 成功失败都把捕获的日志打回 CI 日志, 不丢诊断信息。
cat "$prebuilt_log"
if [[ "$prebuilt_status" != "0" ]]; then
  # annotation 转义: % -> %25, 控制字符 (含 \r/ESC) 删掉,
  # 换行 -> %0A。末尾 30 行且总长封顶, 免得 annotation 被截断
  # 时丢掉最关键的尾部。
  _prebuilt_tail="$(tail -n 30 "$prebuilt_log" | tail -c 4000 | LC_ALL=C tr -d '\000-\010\013-\037\177' | sed 's/%/%25/g' | awk 'BEGIN { ORS = "" } { print $0 "%0A" }')" || _prebuilt_tail="(prebuilt log unreadable)"
  echo "::error title=prebuilt::prebuilt segment failed (exit $prebuilt_status), failing the build (prebuilt user data is mandatory, source dicts are stripped at packaging), last lines of prebuilt.log:%0A${_prebuilt_tail}"
  # 删残包, 不留任何能被误当成产物的 zip, 然后失败构建。
  rm -f "$prebuilt_user/PrebuiltUserData.zip" "$prebuilt_zip_dst"
  exit 1
fi
