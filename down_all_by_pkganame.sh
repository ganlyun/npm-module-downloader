#!/bin/bash

# 检查输入
if [ -z "$1" ]; then
  echo "使用方法: $0 <package-name@version> [output-directory]"
  exit 1
fi

PACKAGE=$1
TARGET_DIR=${2:-"./tgz"}

# 1. 准备目录
mkdir -p "$TARGET_DIR"
ABS_TARGET_DIR=$(realpath "$TARGET_DIR")
TEMP_DIR=$(mktemp -d)

echo "📂 临时目录: $TEMP_DIR"
cd "$TEMP_DIR" || exit

# 2. 初始化并生成精确的依赖树
npm init -y > /dev/null
echo "🔍 正在解析 $PACKAGE 的完整依赖链..."

# 这一步会根据你传入的 @3.25.0 生成精确的 lock 文件
npm install "$PACKAGE" --package-lock-only --all

# 3. 提取 "包名@版本号" 并下载
echo "📥 正在下载精确版本的 .tgz 文件到 $ABS_TARGET_DIR ..."

# 修改后的 Node 逻辑：组合 name + @ + version
node -e "
const lock = require('./package-lock.json');
const pkgs = lock.packages || {};
for (const [path, info] of Object.entries(pkgs)) {
  if (path === '' || !info.version) continue;
  
  // 提取包名：处理 node_modules/ 路径
  // 注意：如果是嵌套依赖，路径可能是 node_modules/A/node_modules/B
  const parts = path.split('node_modules/');
  const name = parts[parts.length - 1];
  
  // 输出格式：name@version
  console.log(\`\${name}@\${info.version}\`);
}
" | sort -u | xargs -I {} sh -c "cd '$ABS_TARGET_DIR' && npm pack {}"

# 4. 清理
rm -rf "$TEMP_DIR"

echo "---"
echo "✅ 下载完成！"
echo "💡 提示：你可以检查 $ABS_TARGET_DIR 下的文件名，现在应该包含版本号了。"
