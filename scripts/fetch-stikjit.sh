#!/usr/bin/env bash
# Downloads the pinned StikJIT.xcframework release for the RocramJITHelper
# extension. The framework is not committed to this repository.
set -euo pipefail

VERSION="2.0.1"
SHA256="c376687326a785f5ed1da8caca08adc709b56919019dd751bca059b92b175d95"
URL="https://github.com/StikDebug/StikJIT/releases/download/${VERSION}/StikJIT.xcframework.zip"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEST="${ROOT}/vendor"
FRAMEWORK="${DEST}/StikJIT.xcframework"

if [ -d "${FRAMEWORK}" ]; then
  echo "StikJIT.xcframework is already present at ${FRAMEWORK}"
  exit 0
fi

mkdir -p "${DEST}"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT

echo "Downloading StikJIT ${VERSION}..."
curl -fsSL -o "${TMP}/StikJIT.xcframework.zip" "${URL}"

if command -v sha256sum >/dev/null 2>&1; then
  echo "${SHA256}  ${TMP}/StikJIT.xcframework.zip" | sha256sum -c -
else
  echo "${SHA256}  ${TMP}/StikJIT.xcframework.zip" | shasum -a 256 -c -
fi

unzip -q "${TMP}/StikJIT.xcframework.zip" -d "${DEST}"
test -d "${FRAMEWORK}"
echo "StikJIT ${VERSION} is ready at ${FRAMEWORK}"
