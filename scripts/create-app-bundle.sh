#!/bin/bash

# 创建 .app bundle 结构
APP_NAME="PureLearnBilibili"
BUILD_DIR=".build/debug"
APP_BUNDLE="${BUILD_DIR}/${APP_NAME}.app"
CONTENTS="${APP_BUNDLE}/Contents"
MACOS="${CONTENTS}/MacOS"
RESOURCES="${CONTENTS}/Resources"

echo "正在创建 ${APP_NAME}.app bundle..."

# 清理旧的 bundle
rm -rf "${APP_BUNDLE}"

# 创建目录结构
mkdir -p "${MACOS}"
mkdir -p "${RESOURCES}"

# 复制可执行文件
cp "${BUILD_DIR}/${APP_NAME}" "${MACOS}/"

# 复制 Info.plist 并替换变量
sed "s/\$(EXECUTABLE_NAME)/${APP_NAME}/g" "Info.plist" > "${CONTENTS}/Info.plist"

# 复制图标资源
if [ -d "Sources/PureLearnBilibili/Resources/Assets.xcassets/AppIcon.appiconset" ]; then
    # 创建 .icns 文件
    ICONSET_DIR="Sources/PureLearnBilibili/Resources/Assets.xcassets/AppIcon.appiconset"
    ICONSET="${BUILD_DIR}/AppIcon.iconset"
    rm -rf "${ICONSET}"
    mkdir -p "${ICONSET}"
    
    # 复制并重命名图标文件以符合 iconutil 的要求
    cp "${ICONSET_DIR}/16.png" "${ICONSET}/icon_16x16.png" 2>/dev/null
    cp "${ICONSET_DIR}/32.png" "${ICONSET}/icon_16x16@2x.png" 2>/dev/null
    cp "${ICONSET_DIR}/32 1.png" "${ICONSET}/icon_32x32.png" 2>/dev/null
    cp "${ICONSET_DIR}/64.png" "${ICONSET}/icon_32x32@2x.png" 2>/dev/null
    cp "${ICONSET_DIR}/128.png" "${ICONSET}/icon_128x128.png" 2>/dev/null
    cp "${ICONSET_DIR}/256.png" "${ICONSET}/icon_128x128@2x.png" 2>/dev/null
    cp "${ICONSET_DIR}/256 1.png" "${ICONSET}/icon_256x256.png" 2>/dev/null
    cp "${ICONSET_DIR}/512.png" "${ICONSET}/icon_256x256@2x.png" 2>/dev/null
    cp "${ICONSET_DIR}/512 1.png" "${ICONSET}/icon_512x512.png" 2>/dev/null
    cp "${ICONSET_DIR}/1024.png" "${ICONSET}/icon_512x512@2x.png" 2>/dev/null
    
    # 转换为 .icns
    iconutil -c icns "${ICONSET}" -o "${RESOURCES}/AppIcon.icns"
    rm -rf "${ICONSET}"
    
    echo "图标文件已创建"
fi

echo "${APP_NAME}.app bundle 创建完成！"
echo "运行: open ${APP_BUNDLE}"
