#!/usr/bin/env bash
# 将 myconf/rime 里的配置软链接到鼠须管用户目录 ~/Library/Rime，
# 并按需下载雾凇中文词库（不入仓库）。可重复执行（幂等）。
# 用法：./rime/setup.sh [--update-dicts | --skip-dicts]
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")" && pwd)"
RIME_DIR="${RIME_DIR:-$HOME/Library/Rime}"
BACKUP_DIR="$RIME_DIR/backup"
RIME_ICE_REF="${RIME_ICE_REF:-main}"
RIME_ICE_BASE="${RIME_ICE_BASE:-https://raw.githubusercontent.com/iDvel/rime-ice/$RIME_ICE_REF}"

update_dicts=0
skip_dicts=0
for arg in "$@"; do
    case "$arg" in
        --update-dicts) update_dicts=1 ;;
        --skip-dicts)   skip_dicts=1 ;;
        -h|--help)
            echo "用法: $0 [--update-dicts | --skip-dicts]"
            exit 0
            ;;
        *)
            echo "未知参数: $arg" >&2
            echo "用法: $0 [--update-dicts | --skip-dicts]" >&2
            exit 1
            ;;
    esac
done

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

# 按需下载雾凇词库到 $RIME_DIR（不进 Git 仓库），格式：远端路径:本地路径
rime_ice_dicts=(
    'rime_ice.dict.yaml:rime_ice.dict.yaml'
    'cn_dicts/8105.dict.yaml:cn_dicts/8105.dict.yaml'
    'cn_dicts/base.dict.yaml:cn_dicts/base.dict.yaml'
    'cn_dicts/ext.dict.yaml:cn_dicts/ext.dict.yaml'
    'cn_dicts/tencent.dict.yaml:cn_dicts/tencent.dict.yaml'
    'cn_dicts/others.dict.yaml:cn_dicts/others.dict.yaml'
    'en_dicts/cn_en.txt:cn_dicts/cn_en.txt'
)

if [ "$skip_dicts" -eq 0 ]; then
    for entry in "${rime_ice_dicts[@]}"; do
        remote="${entry%%:*}"
        local_rel="${entry#*:}"
        dst="$RIME_DIR/$local_rel"
        if [ "$update_dicts" -eq 0 ] && [ -s "$dst" ]; then
            echo "  OK  $dst (已存在)"
            continue
        fi
        if ! command -v curl >/dev/null 2>&1; then
            echo "缺少 curl，无法下载词库 $remote" >&2
            exit 1
        fi
        mkdir -p "$(dirname "$dst")"
        url="$RIME_ICE_BASE/$remote"
        tmp="$dst.tmp.$$"
        trap 'rm -f "${tmp:-}"' EXIT
        echo "  GET $url"
        if ! curl -fsSL --retry 2 --connect-timeout 15 "$url" -o "$tmp" || [ ! -s "$tmp" ]; then
            rm -f "$tmp"
            trap - EXIT
            echo "下载失败: $url" >&2
            exit 1
        fi
        mv "$tmp" "$dst"
        trap - EXIT
        echo "  OK  $dst"
    done
fi

echo "==> 完成。请在鼠须管菜单中「重新部署」使配置生效。"
