#!/bin/bash
# Tests install.sh against a release served from a local directory.
#
# Usage: install_test.sh <install.sh> <release archive>
set -euo pipefail

install_sh="$(realpath "${1:?usage: install_test.sh <install.sh> <archive>}")"
archive="$(realpath "${2:?usage: install_test.sh <install.sh> <archive>}")"
readonly install_sh archive

root="$(mktemp -d "${TEST_TMPDIR:-/tmp}/install_test.XXXXXX")"
readonly root
readonly version="v9.9.9"

case "$(uname -m)" in
  x86_64|amd64) arch="amd64" ;;
  i386|i486|i586|i686) arch="386" ;;
  *) echo "SKIP: no release for $(uname -m)"; exit 0 ;;
esac
readonly name="pcc-${version}-linux-${arch}.tar.gz"

# A fake release: curl reads file:// URLs, so no network is needed.
readonly rel="${root}/repo/releases/download/${version}"
mkdir -p "${rel}"
cp "${archive}" "${rel}/${name}"
(cd "${rel}" && sha256sum "${name}" > SHA256SUMS)

export HOME="${root}/home"
unset XDG_CONFIG_HOME
mkdir -p "${HOME}/.local/state/pcc/db"
echo "precious" > "${HOME}/.local/state/pcc/db/db.sqlite"
export PCC_REPO_URL="file://${root}/repo"

fail() { echo "FAIL: $*" >&2; exit 1; }

# 1. Fresh install.
"${install_sh}" --version "${version}"
[[ -x "${HOME}/.config/pcc/bin/pcc" ]] || fail "binary missing"
[[ -f "${HOME}/.config/pcc/lua/pcc/init.lua" ]] || fail "plugin missing"
[[ "$(readlink "${HOME}/.local/bin/pcc")" == "${HOME}/.config/pcc/bin/pcc" ]] || fail "link wrong"
"${HOME}/.local/bin/pcc" --version >/dev/null || fail "binary does not run"

# 2. A second run changes nothing.
before="$(stat -c %i "${HOME}/.config/pcc")"
out="$("${install_sh}" --version "${version}")"
[[ "${out}" == *"already installed"* ]] || fail "second run did not detect the install: ${out}"
[[ "$(stat -c %i "${HOME}/.config/pcc")" == "${before}" ]] || fail "second run replaced the directory"

# 3. A manual copy of the binary in ~/.local/bin is replaced by the link.
rm "${HOME}/.local/bin/pcc"
cp "${HOME}/.config/pcc/bin/pcc" "${HOME}/.local/bin/pcc"
"${install_sh}" --version "${version}"
[[ -L "${HOME}/.local/bin/pcc" ]] || fail "manual copy was not replaced by a link"

# 4. A bad checksum stops the install and keeps the old one.
echo "0000000000000000000000000000000000000000000000000000000000000000  ${name}" > "${rel}/SHA256SUMS"
if "${install_sh}" --version "${version}" --force 2>/dev/null; then
  fail "install succeeded with a bad checksum"
fi
[[ -x "${HOME}/.config/pcc/bin/pcc" ]] || fail "old install lost after a failed run"
[[ -z "$(find "${HOME}/.config" -maxdepth 1 -name '.pcc-install.*')" ]] || fail "work directory left behind"

# 5. The database is untouched.
[[ "$(cat "${HOME}/.local/state/pcc/db/db.sqlite")" == "precious" ]] || fail "database changed"

echo "OK"
