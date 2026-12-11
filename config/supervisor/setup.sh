#!/bin/bash
# supervisor: 把本目录的 *.conf 链接到 /etc/supervisor/conf.d/ 并让 supervisord 加载
# 幂等：重复执行只做 relink + reread/update
#
# sudo ./config/supervisor/setup.sh

set -euo pipefail

script_path=$(realpath "$0")
script_dir=$(dirname "$script_path")
target_dir=/etc/supervisor/conf.d

if [[ $(id -u) != 0 ]]; then
    echo "需要 root 才能写 $target_dir: sudo $0" >&2
    exit 1
fi

mkdir -p "$target_dir"

for src in "$script_dir"/*.conf; do
    [[ -e $src ]] || continue
    dest="$target_dir/$(basename "$src")"
    if [[ -e $dest && ! -L $dest ]]; then
        # 已有真实文件则备份，避免悄悄覆盖别人的配置
        mv -v "$dest" "$dest.bak"
    fi
    ln -sfv "$src" "$dest"
done

supervisorctl reread
supervisorctl update
supervisorctl status
