#!/usr/bin/env bash
#
#
set -e

# ------------- 参数与默认值 -------------
# 第 1 个参数：待下载清单文件（默认 npm_deps_name.txt，重试时传 failed_packages.txt）
# 第 2 个参数：registry 地址
INPUT_FILE=${1:-npm_deps_name.txt}
REG=${2:-"https://registry.npmmirror.com"}
FAILED_FILE="failed_packages.txt"

# 定义输出目录
OUTPUT_DIR="./tgz"
mkdir -p "$OUTPUT_DIR"

if [[ ! -r $INPUT_FILE ]]; then
    echo "清单文件不存在或不可读：$INPUT_FILE" >&2
    exit 1
fi

# 临时文件：元数据 + curl 错误输出，全程复用，退出时统一清理
TMP=$(mktemp)
CURL_ERR=$(mktemp)
trap 'rm -f "$TMP" "$CURL_ERR"' EXIT

# ------------- 进度条 -------------
BAR_WIDTH=30   # 进度条格子数
LABEL_MAX=40   # 标签最大长度（超出截断，避免进度条换行）

# 截断过长标签
short_label() {
    local s="$1"
    if (( ${#s} > LABEL_MAX )); then
        printf '%s~' "${s:0:$((LABEL_MAX - 1))}"
    else
        printf '%s' "$s"
    fi
}

# curl 失败原因（从捕获的 stderr 提取，为空则不显示）
curl_error_hint() {
    local msg
    msg=$(tr '\n' ' ' < "$CURL_ERR" | sed 's/  */ /g; s/^ *//; s/ *$//')
    if [[ -n $msg ]]; then
        printf '(%s)' "$msg"
    fi
}

# render_progress <已完成数> <总数> <标签>
render_progress() {
    local current=$1 total=$2 label
    label=$(short_label "$3")

    local filled=0 pct=100
    if (( total > 0 )); then
        filled=$(( current * BAR_WIDTH / total ))
        pct=$(( current * 100 / total ))
    fi
    local empty=$(( BAR_WIDTH - filled ))

    # 用空格占位再替换，拼出 '#' / '-' 组成的进度条
    local bar tail
    printf -v bar '%*s' "$filled" ''
    bar=${bar// /#}
    printf -v tail '%*s' "$empty" ''
    tail=${tail// /-}

    if [[ -t 2 ]]; then
        # 终端：同行原地刷新
        printf '\r\033[K[%s%s] %3d%% (%d/%d) %s' \
            "$bar" "$tail" "$pct" "$current" "$total" "$label" >&2
    else
        # 非终端（日志/重定向）：逐行输出，不做回车刷新
        printf '[%s%s] %3d%% (%d/%d) %s\n' \
            "$bar" "$tail" "$pct" "$current" "$total" "$label" >&2
    fi
}

# ------------- 下载单个包 -------------
# 成功返回 0；失败时将原因写入全局 FAIL_REASON 并返回 1（不退出整个脚本）
download_one() {
    FAIL_REASON=""

    local SPEC
    SPEC=$(echo "$1" | sed 's|^/||; s|%2[fF]|/|g')

    # ------------- 解析包坐标 -------------
    local NAME VERSION
    if [[ $SPEC =~ ^((@[^/]+/)?[^/]+)/-/.+-([0-9][^/]*)\.tgz$ ]]; then
        # 形如 /@scope/name/-/name-1.2.3.tgz；版本必须以数字开头，
        # 避免贪婪匹配把 66.1.0-beta.5 这种预发布版本截成 beta.5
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
        FAIL_REASON="无法解析包名"
        return 1
    fi

    # URL 编码 scope 里的 / → %2f
    local SAFE_NAME=${NAME//\//%2f}
    # 移除开头的 / (如果存在)
    SAFE_NAME=${SAFE_NAME#%2f}

    # ------------- 查询 registry -------------
    local META_URL="$REG/$SAFE_NAME"

    # -sS：静默、但把错误写 stderr（进度条模式下不能污染终端）
    if ! curl -sSLf -o "$TMP" "$META_URL" 2>"$CURL_ERR"; then
        FAIL_REASON="获取 registry 元数据失败 $(curl_error_hint)"
        return 1
    fi

    # 根据 tag 或版本号取真正版本
    local VER
    if [[ $VERSION =~ ^[0-9] ]]; then
        # 指定了具体版本
        VER=$VERSION
    else
        # tag → 查 dist-tags
        VER=$(jq -r --arg v "$VERSION" '.["dist-tags"][$v] // empty' "$TMP")
        if [[ -z $VER ]]; then
            FAIL_REASON="版本/标签 '$VERSION' 不存在"
            return 1
        fi
    fi

    # ------------- 拼出 tgz 路径 -------------
    local TGZ
    TGZ=$(jq -r --arg v "$VER" '.versions[$v].dist.tarball // empty' "$TMP")
    if [[ -z $TGZ ]]; then
        FAIL_REASON="版本 $VER 未发布或 registry 返回格式异常"
        return 1
    fi

    local FILE="./tgz/$(basename "$TGZ")"

    # 下载 .tgz 文件（关闭 curl 自带进度，改用本脚本的进度条）
    if ! curl -sSLf -o "$FILE" "$TGZ" 2>"$CURL_ERR"; then
        FAIL_REASON="下载失败 $(curl_error_hint)"
        return 1
    fi

    return 0
}

# ------------- 逐个下载（去重、跳过空行）-------------
mapfile -t PKGS < <(awk 'NF && !seen[$0]++' "$INPUT_FILE")
TOTAL=${#PKGS[@]}

# 单个包失败只记录、不中断，继续处理后面的包
FAILED=()
FAILED_REASON=()

idx=0
for line in "${PKGS[@]}"; do
    idx=$((idx + 1))
    if ! download_one "$line"; then
        FAILED+=("$line")
        FAILED_REASON+=("$FAIL_REASON")
    fi
    render_progress "$idx" "$TOTAL" "$line"
done

# 终端模式下进度条是原地刷新的，结束后补一个换行
if [[ -t 2 ]]; then
    printf '\n' >&2
fi

# ------------- 汇总失败的包 -------------
if (( ${#FAILED[@]} > 0 )); then
    # 失败清单落盘，便于直接重试
    printf '%s\n' "${FAILED[@]}" > "$FAILED_FILE"
    echo "========================================" >&2
    echo "以下 ${#FAILED[@]} 个包下载失败（已写入 $FAILED_FILE）：" >&2
    for i in "${!FAILED[@]}"; do
        printf '  %s  —— %s\n' "${FAILED[$i]}" "${FAILED_REASON[$i]}" >&2
    done
    echo "重试：$0 $FAILED_FILE" >&2
    echo "========================================" >&2
    exit 1
fi

# 全部成功：清掉上次遗留的失败清单
if [[ -e $FAILED_FILE ]]; then
    rm -f "$FAILED_FILE"
fi

echo "全部下载完成。"
