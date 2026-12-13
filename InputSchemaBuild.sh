#!/usr/bin/env bash
# encoding: utf-8
set -e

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
    # Step 3 词典权重重校准: 用随仓库 vendored 的重校准版 cn_dicts
    # 覆盖上游原表 (整表按对话语料词频同一公式重算, 不是逐词打补丁)。
    # 已装设备的旧文件由运行时的 DictRecalibrationCleanup 在部署时
    # 覆盖 (zip 只在首次运行/重置时才解压, 老用户升级收不到)。
    # 源文件缺失时直接失败, 免得脏包出厂。
    for _dict in 8105 base ext others tencent; do
      _src="$CI_PRIMARY_REPOSITORY_PATH/Resources/SharedSupport/${_dict}.dict.yaml"
      if [[ ! -f "$_src" ]]; then
        echo "ERROR: 缺少重校准词典表 $_src" >&2
        exit 1
      fi
      cp "$_src" "cn_dicts/${_dict}.dict.yaml"
    done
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

