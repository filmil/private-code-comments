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
readonly new_version="v9.10.0"
readonly new_name="pcc-${new_version}-linux-${arch}.tar.gz"

# Fake releases: curl reads file:// URLs, so no network is needed.
readonly rel="${root}/repo/releases/download/${version}"
mkdir -p "${rel}"
cp "${archive}" "${rel}/${name}"
(cd "${rel}" && sha256sum "${name}" > SHA256SUMS)

# The newer release has an entry for another machine type first, as the real
# SHA256SUMS does.
readonly new_rel="${root}/repo/releases/download/${new_version}"
mkdir -p "${new_rel}"
cp "${archive}" "${new_rel}/${new_name}"
(
  cd "${new_rel}"
  echo "1111111111111111111111111111111111111111111111111111111111111111  pcc-${new_version}-linux-other.tar.gz" > SHA256SUMS
  sha256sum "${new_name}" >> SHA256SUMS
)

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

# 5. A SHA256SUMS without this machine's entry stops the install.
echo "1111111111111111111111111111111111111111111111111111111111111111  pcc-${version}-linux-other.tar.gz" > "${rel}/SHA256SUMS"
if "${install_sh}" --version "${version}" --force 2>/dev/null; then
  fail "install succeeded without a checksum entry"
fi
[[ -x "${HOME}/.config/pcc/bin/pcc" ]] || fail "old install lost after a missing checksum entry"

# 6. An update replaces the whole directory: files of the old version go away.
touch "${HOME}/.config/pcc/stale-file"
"${install_sh}" --version "${new_version}"
[[ "$(cat "${HOME}/.config/pcc/.installed-version")" == "${new_version}" ]] || fail "version file not updated"
[[ ! -e "${HOME}/.config/pcc/stale-file" ]] || fail "old file survived the update"
[[ -z "$(find "${HOME}/.config" -maxdepth 1 -name '.pcc-install.*')" ]] || fail "work directory left behind after the update"
"${HOME}/.local/bin/pcc" --version >/dev/null || fail "binary does not run after the update"

# 7. Relative --prefix and --bin-dir give an absolute link, and a second run
#    finds the install.
mkdir "${root}/cwd"
(
  cd "${root}/cwd"
  "${install_sh}" --version "${new_version}" --prefix rel/config --bin-dir rel/bin
  [[ "$(readlink rel/bin/pcc)" == "${root}/cwd/rel/config/pcc/bin/pcc" ]] || fail "relative prefix: link wrong"
  out="$("${install_sh}" --version "${new_version}" --prefix rel/config --bin-dir rel/bin)"
  [[ "${out}" == *"already installed"* ]] || fail "relative prefix: second run reinstalled"
)

# 8. XDG_CONFIG_HOME moves the default prefix.
XDG_CONFIG_HOME="${root}/xdg" "${install_sh}" --version "${new_version}" --bin-dir "${root}/xdg-bin"
[[ -x "${root}/xdg/pcc/bin/pcc" ]] || fail "XDG_CONFIG_HOME not used"

# 9. A dangling link in place of the install directory is replaced.
mkdir "${root}/dangling"
ln -s "${root}/nowhere" "${root}/dangling/pcc"
"${install_sh}" --version "${new_version}" --prefix "${root}/dangling" --bin-dir "${root}/dangling-bin"
[[ -x "${root}/dangling/pcc/bin/pcc" ]] || fail "dangling link not replaced"

# 10. A directory in place of the link is refused, not filled.
mkdir -p "${root}/dirbin/pcc"
if "${install_sh}" --version "${new_version}" --prefix "${root}/dirprefix" --bin-dir "${root}/dirbin" 2>/dev/null; then
  fail "install succeeded over a directory named pcc"
fi
[[ -z "$(ls -A "${root}/dirbin/pcc")" ]] || fail "wrote into the directory named pcc"

# 11. The database is untouched.
[[ "$(cat "${HOME}/.local/state/pcc/db/db.sqlite")" == "precious" ]] || fail "database changed"

echo "OK"
