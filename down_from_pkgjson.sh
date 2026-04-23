#!/bin/bash

# --- 参数处理 ---
# 如果提供了参数，则下载该特定包及其依赖；
# 如果没提供参数，则下载当前目录下 package.json 声明的所有依赖。
TARGET_PKG=$1
TARGET_DIR="./tgz"

# 创建目标目录
mkdir -p "$TARGET_DIR"
ABS_TARGET_DIR=$(realpath "$TARGET_DIR")

# 创建临时工作环境，避免污染当前项目
TEMP_DIR=$(mktemp -d)
echo "📂 正在临时目录中准备依赖树: $TEMP_DIR"

if [ -n "$TARGET_PKG" ]; then
    # 模式 A: 下载指定包及其依赖
    cd "$TEMP_DIR" || exit
    npm init -y > /dev/null
    echo "🔍 正在解析 $TARGET_PKG 的依赖树..."
    npm install "$TARGET_PKG" --package-lock-only --all
else
    # 模式 B: 下载当前项目的依赖
    if [ ! -f "package.json" ]; then
        echo "❌ 错误: 当前目录下未找到 package.json，且未指定包名。"
        exit 1
    fi
    cp package.json "$TEMP_DIR/"
    [ -f "package-lock.json" ] && cp package-lock.json "$TEMP_DIR/"
    cd "$TEMP_DIR" || exit
    echo "🔍 正在解析当前项目的依赖树..."
    npm install --package-lock-only --all
fi

# --- 核心下载逻辑 ---
echo "📥 开始下载所有精确版本的 .tgz 文件到 $ABS_TARGET_DIR ..."

# 使用 Node.js 处理 package-lock.json，确保提取的是 "包名@版本号"
node -e "
const lock = require('./package-lock.json');
const packages = lock.packages || {};
const deps = new Set();

for (const [path, info] of Object.entries(packages)) {
    if (path === '' || !info.version) continue;
    
    // 兼容 npm 7+ 的路径格式，提取真实的包名
    const parts = path.split('node_modules/');
    const name = parts[parts.length - 1];
    
    // 拼接成精确的下载地址：name@version
    deps.add(\`\${name}@\${info.version}\`);
}

deps.forEach(dep => console.log(dep));
" | sort -u | xargs -I {} sh -c "cd '$ABS_TARGET_DIR' && echo '📦 下载中: {}' && npm pack {} --quiet"

# 清理临时目录
rm -rf "$TEMP_DIR"

echo "------------------------------------------"
echo "✅ 大功告成！"
echo "📦 存储位置: $ABS_TARGET_DIR"
echo "📊 文件总数: $(ls "$ABS_TARGET_DIR" | wc -l)"
