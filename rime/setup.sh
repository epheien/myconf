#!/usr/bin/env bash
# 将 myconf/rime 里的配置软链接到鼠须管用户目录 ~/Library/Rime
# 可重复执行（幂等）
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")" && pwd)"
RIME_DIR="${RIME_DIR:-$HOME/Library/Rime}"
BACKUP_DIR="$RIME_DIR/backup"

mkdir -p "$RIME_DIR"

shopt -s nullglob
files=()
for pattern in '*.custom.yaml' '*.dict.yaml' '*.schema.yaml' 'custom_phrase.txt' 'rime.lua'; do
    for f in "$REPO_DIR"/$pattern; do
        if [ -f "$f" ]; then
            files+=("$f")
        fi
    done
done
if [ -d "$REPO_DIR/en_dicts" ]; then
    files+=("$REPO_DIR/en_dicts")
fi
shopt -u nullglob

if [ "${#files[@]}" -eq 0 ]; then
    echo "未在 $REPO_DIR 找到 Rime 配置文件" >&2
    exit 1
fi

for src in "${files[@]}"; do
    name="$(basename "$src")"
    dst="$RIME_DIR/$name"

    # 已是指向仓库文件的软链接，跳过
    if [ -L "$dst" ] && [ "$(readlink "$dst")" = "$src" ]; then
        echo "  OK  $dst -> $src"
        continue
    fi

    # 现有非链接文件：内容相同直接删除，不同则备份
    if [ -e "$dst" ] && [ ! -L "$dst" ]; then
        if [ -f "$src" ] && [ -f "$dst" ] && cmp -s "$src" "$dst"; then
            rm "$dst"
        else
            mkdir -p "$BACKUP_DIR"
            backup="$BACKUP_DIR/$name.$(date +%Y%m%d-%H%M%S)"
            if [ -e "$backup" ]; then
                suffix=1
                while [ -e "$backup.$suffix" ]; do
                    suffix=$((suffix + 1))
                done
                backup="$backup.$suffix"
            fi
            mv "$dst" "$backup"
            echo "  BAK $dst -> $backup"
        fi
    elif [ -L "$dst" ]; then
        echo "  RELINK $dst (原为 -> $(readlink "$dst"))"
    fi

    ln -sfn "$src" "$dst"
    echo "  OK  $dst -> $src"
done

echo "==> 完成。请在鼠须管菜单中「重新部署」使配置生效。"
