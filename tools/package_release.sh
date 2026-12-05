#!/usr/bin/env bash
# Build a clean, self-contained Steam Workshop release folder in dist/BossMeter/.
# Excludes unit tests, developer tools, docs, editor metadata, and OS junk files.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${1:-${ROOT_DIR}/dist/BossMeter}"

echo "[package] Building clean release package at: ${OUT_DIR}"
rm -rf "${OUT_DIR}"
mkdir -p "${OUT_DIR}"

cp "${ROOT_DIR}/modinfo.lua" "${OUT_DIR}/"
cp "${ROOT_DIR}/modmain.lua" "${OUT_DIR}/"
cp "${ROOT_DIR}/LICENSE" "${OUT_DIR}/"

for asset in modicon.xml modicon.tex; do
    if [[ -f "${ROOT_DIR}/${asset}" ]]; then
        cp "${ROOT_DIR}/${asset}" "${OUT_DIR}/"
    else
        echo "[package] WARNING: Missing ${asset} in repository root!" >&2
    fi
done

cp -R "${ROOT_DIR}/scripts" "${OUT_DIR}/scripts"
find "${OUT_DIR}" -name ".DS_Store" -delete

echo "[package] Done. Packaged files:"
find "${OUT_DIR}" -type f | sort | sed "s|${OUT_DIR}/|  |"
