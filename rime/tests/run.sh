#!/bin/bash
# 在独立 HOME 中执行，既不发送系统按键，也不访问正在运行的鼠须管。
set -euo pipefail
cd "$(dirname "$0")/../.."
test_home="$(mktemp -d "${TMPDIR:-/tmp}/rime-check.XXXXXX")"
trap 'rm -rf "$test_home"' EXIT
mkdir -p "$test_home/Library/Rime"
export HOME="$test_home" RIME_TEST_HOME="$test_home"
lua rime/tests/compat.lua
lua rime/tests/switch.lua
