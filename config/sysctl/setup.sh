#!/bin/bash
# sysctl: 把本目录的 *.conf 链接到 /etc/sysctl.d/ 并立即应用
# 幂等：重复执行只做 relink + 重新加载
#
# sudo ./config/sysctl/setup.sh

set -euo pipefail

script_path=$(realpath "$0")
script_dir=$(dirname "$script_path")
target_dir=/etc/sysctl.d

if [[ $(id -u) != 0 ]]; then
    echo "需要 root 才能写 $target_dir: sudo $0" >&2
    exit 1
fi

mkdir -p "$target_dir"

for src in "$script_dir"/*.conf; do
    [[ -e $src ]] || continue
    dest="$target_dir/$(basename "$src")"
    if [[ -e $dest && ! -L $dest ]]; then
        # 已有真实文件则备份，避免悄悄覆盖
        mv -v "$dest" "$dest.bak"
    fi
    ln -sfv "$src" "$dest"
    sysctl -q -p "$dest"
done

sysctl net.ipv4.ip_forward net.ipv4.conf.default.rp_filter net.ipv4.conf.all.rp_filter
