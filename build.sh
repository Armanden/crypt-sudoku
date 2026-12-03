#!/usr/bin/env bash
set -euo pipefail

export ODIN_ROOT="${ODIN_ROOT:-/home/macro/Builds/Odin}"
cd "$(dirname "$0")"
mkdir -p bin

odin build . -out:bin/crypt-sudoku -debug
