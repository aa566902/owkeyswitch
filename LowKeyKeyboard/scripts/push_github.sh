#!/bin/bash
# 把源码推送到你的 GitHub 仓库
# 用法：./scripts/push_github.sh git@github.com:你的用户名/仓库名.git
#   或：./scripts/push_github.sh https://github.com/你的用户名/仓库名.git
set -e
REMOTE="$1"
if [ -z "$REMOTE" ]; then
  echo "用法: $0 <git remote url>"
  exit 1
fi
cd "$(dirname "$0")/.."
git remote remove origin 2>/dev/null || true
git remote add origin "$REMOTE"
git branch -M main
git push -u origin main
echo "已推送到 $REMOTE"
