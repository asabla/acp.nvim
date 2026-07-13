#!/bin/sh
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
default_data_home=${XDG_DATA_HOME:-"${HOME}/.local/share"}
snacks=${SNACKS_NVIM_PATH:-"${default_data_home}/nvim/lazy/snacks.nvim"}

for executable in bash nvim vhs ffmpeg; do
  if ! command -v "${executable}" >/dev/null 2>&1; then
    echo "required executable is unavailable: ${executable}" >&2
    exit 1
  fi
done

if [ ! -f "${snacks}/lua/snacks/init.lua" ]; then
  echo "snacks.nvim was not found at ${snacks}" >&2
  echo "Set SNACKS_NVIM_PATH to an existing snacks.nvim checkout." >&2
  exit 1
fi

workspace=/tmp/acp-nvim-demo
if [ -e "${workspace}" ]; then
  echo "demo workspace already exists: ${workspace}" >&2
  echo "Remove it after confirming that it contains no needed files." >&2
  exit 1
fi
mkdir "${workspace}"
cleanup() {
  rm -rf -- "${workspace}"
}
trap cleanup EXIT HUP INT TERM

mkdir -p \
  "${workspace}/xdg/config" \
  "${workspace}/xdg/data" \
  "${workspace}/xdg/state"
cp "${root}/scripts/demo/fixture/calculator.lua" "${workspace}/calculator.lua"

export ACP_NVIM_DEMO_ROOT="${root}"
export ACP_NVIM_DEMO_WORKSPACE="${workspace}"
export SNACKS_NVIM_PATH="${snacks}"

cd "${root}"
mkdir -p docs/assets
vhs scripts/demo/demo.tape
ffmpeg -hide_banner -loglevel error -y \
  -ss 14 -i docs/assets/demo.gif -frames:v 1 docs/assets/demo.png
