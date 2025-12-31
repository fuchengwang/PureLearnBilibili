#!/bin/bash

# 构建和运行 PureLearnBilibili 应用

set -e

echo "🔨 正在构建应用..."
swift build

echo "📦 正在创建 .app bundle..."
./scripts/create-app-bundle.sh

echo "🚀 正在启动应用..."
open .build/debug/PureLearnBilibili.app
