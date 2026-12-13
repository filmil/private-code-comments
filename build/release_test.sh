#!/bin/bash
# Checks that the release archive has exactly the expected files, and that the
# binary in it is executable.
#
# Usage: release_test.sh <path to pcc-*.tar.gz>
set -euo pipefail

readonly archive="${1:?usage: release_test.sh <archive>}"

readonly want="pcc/LICENSE
pcc/README.md
pcc/bin/pcc
pcc/lua/pcc/init.lua"

# List regular files only, without a leading "./".
got="$(tar -tzvf "${archive}" | awk '$1 !~ /^d/ {print $NF}' | sed 's|^\./||' | LC_ALL=C sort)"
readonly got

if [[ "${got}" != "${want}" ]]; then
  echo "unexpected archive contents" >&2
  diff <(echo "${want}") <(echo "${got}") >&2 || true
  exit 1
fi

mode="$(tar -tzvf "${archive}" | awk '$NF ~ /pcc\/bin\/pcc$/ {print $1}')"
readonly mode
if [[ "${mode}" != -rwxr-xr-x ]]; then
  echo "pcc/bin/pcc has mode ${mode}, want -rwxr-xr-x" >&2
  exit 1
fi

# The plugin finds the binary relative to its own file. Check that the path
# it uses leads to the binary in the unpacked archive.
unpack="$(mktemp -d "${TEST_TMPDIR:-/tmp}/release_test.XXXXXX")"
readonly unpack
tar -xzf "${archive}" -C "${unpack}"
readonly plugin_dir="${unpack}/pcc/lua/pcc/"
if ! grep -qF 'script_path() .. "../../bin/pcc"' "${plugin_dir}init.lua"; then
  echo "init.lua no longer uses the default binary path this test checks" >&2
  exit 1
fi
if [[ ! -x "${plugin_dir}../../bin/pcc" ]]; then
  echo "the plugin's default binary path does not lead to pcc/bin/pcc" >&2
  exit 1
fi

echo "OK: ${archive}"
