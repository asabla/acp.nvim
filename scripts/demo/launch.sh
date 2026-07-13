#!/bin/sh
set -eu

cd "${ACP_NVIM_DEMO_WORKSPACE}"
export XDG_CONFIG_HOME="${ACP_NVIM_DEMO_WORKSPACE}/xdg/config"
export XDG_DATA_HOME="${ACP_NVIM_DEMO_WORKSPACE}/xdg/data"
export XDG_STATE_HOME="${ACP_NVIM_DEMO_WORKSPACE}/xdg/state"
export PATH="${ACP_NVIM_DEMO_ROOT}/scripts/demo/bin:${PATH}"

exec nvim --clean -u "${ACP_NVIM_DEMO_ROOT}/scripts/demo/init.lua" calculator.lua
