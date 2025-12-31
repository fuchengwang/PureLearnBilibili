#!/usr/bin/env bash
set -euo pipefail

# 清除 PureLearnBilibili 的 SwiftData(SQLite) 数据库文件。
# 默认删除：~/Library/Application Support/PureLearnBilibili/default.store 及其 -wal/-shm 等伴随文件。
# 用法：
#   ./scripts/clear-db.sh            # 交互确认
#   ./scripts/clear-db.sh --force    # 不确认直接删除
#   ./scripts/clear-db.sh --path '/path/to/default.store'

force=0
store_path="$HOME/Library/Application Support/PureLearnBilibili/default.store"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --force|-f)
      force=1
      shift
      ;;
    --path)
      store_path="$2"
      shift 2
      ;;
    --help|-h)
      sed -n '1,80p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      echo "Unknown arg: $1" >&2
      exit 2
      ;;
  esac
done

# 同目录下可能还有 WAL/SHM 或 backup 文件
store_dir="$(dirname "$store_path")"
base_name="$(basename "$store_path")"

candidates=(
  "$store_path"
  "$store_path-wal"
  "$store_path-shm"
  "$store_dir/$base_name.sqlite"
  "$store_dir/$base_name.sqlite-wal"
  "$store_dir/$base_name.sqlite-shm"
)

# 在 set -u 下，先初始化，避免未定义数组导致 unbound variable。
extra=()

echo "Target store path: $store_path"

found_any=0
for f in "${candidates[@]}"; do
  if [[ -e "$f" ]]; then
    found_any=1
    echo "Will delete: $f"
  fi
done

# 额外匹配：default.store*（谨慎：只在目标目录内）
shopt -s nullglob
extra=("$store_dir/${base_name}"*)
shopt -u nullglob

set +u
for f in "${extra[@]}"; do
  # 避免重复输出
  if [[ -e "$f" ]]; then
    echo "Will delete: $f"
    found_any=1
  fi
done
set -u

if [[ $found_any -eq 0 ]]; then
  echo "No store files found. Nothing to do."
  exit 0
fi

if [[ $force -ne 1 ]]; then
  echo
  read -r -p "Confirm delete these files? (y/N) " ans
  case "${ans:-}" in
    y|Y|yes|YES) ;;
    *)
      echo "Cancelled."
      exit 1
      ;;
  esac
fi

# 删除
set +u
for f in "${candidates[@]}" "${extra[@]}"; do
  if [[ -e "$f" ]]; then
    rm -f "$f"
  fi
done
set -u

echo "Done. Database cleared."
