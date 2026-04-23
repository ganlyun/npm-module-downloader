#!/usr/bin/env bash
#
#
set -e

# ------------- 参数与默认值 -------------
# SPEC=${1:-""}
REG=${2:-"https://registry.npmmirror.com"}

# 定义输出目录
OUTPUT_DIR="./tgz"
mkdir -p "$OUTPUT_DIR"

while IFS= read -r line; do
    SPEC=$(echo "$line" | sed 's|^/||; s|%2f|/|g')

echo $SPEC

# ------------- 解析包坐标 -------------
if [[ $SPEC =~ ^((@[^/]+/)?[^/]+)/-/.+-(.+)\.tgz$ ]]; then
    NAME="${BASH_REMATCH[1]}"
    VERSION="${BASH_REMATCH[3]}"
elif [[ $SPEC =~ ^(@[^/]+/[^@]+)(@(.+))?$ ]]; then
    # 形如 @scope/name@version
    NAME="${BASH_REMATCH[1]}"
    VERSION="${BASH_REMATCH[3]:-latest}"
elif [[ $SPEC =~ ^([^@]+)(@(.+))?$ ]]; then
    NAME="${BASH_REMATCH[1]}"
    VERSION="${BASH_REMATCH[3]:-latest}"
else
    echo "无法解析包名：$SPEC" >&2; exit 1
fi

echo "包名: $NAME, 版本: $VERSION"

# URL 编码 scope 里的 / → %2f
SAFE_NAME=${NAME//\//%2f}

# ------------- 查询 registry -------------
META_URL="$REG/$SAFE_NAME"
TMP=$(mktemp)
trap 'rm -f "$TMP"' EXIT

curl -sSfL "$META_URL" > "$TMP"

# 根据 tag 或版本号取真正版本
if [[ $VERSION =~ ^[0-9] ]]; then
    # 指定了具体版本
    VER=$VERSION
else
    # tag → 查 dist-tags
    VER=$(jq -r --arg v "$VERSION" '.["dist-tags"][$v] // empty' "$TMP")
    [[ -z $VER ]] && { echo "版本/标签 '$VERSION' 不存在" >&2; exit 1; }
fi

# ------------- 拼出 tgz 路径 -------------
TGZ=$(jq -r --arg v "$VER" '.versions[$v].dist.tarball // empty' "$TMP")
[[ -z $TGZ ]] && { echo "版本 $VER 未发布或 registry 返回格式异常" >&2; exit 1; }

echo "$TGZ"

FILE="./tgz/$(basename "$TGZ")"

  # 下载 .tgz 文件
  curl -o "$FILE" -L "$TGZ"

done < npm_deps_name.txt
