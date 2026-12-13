#!/bin/bash
# Installs or updates Private Code Comments (pcc) from a GitHub release.
#
# It downloads the release archive for this machine, checks its SHA-256
# against the release's SHA256SUMS file, and unpacks it as
# `${XDG_CONFIG_HOME:-$HOME/.config}/pcc`. It also links the binary as
# `$HOME/.local/bin/pcc`.
#
# A second run with the same version changes nothing. The comment database
# (in `$HOME/.local/state`) is never touched.
#
# Releases exist for Linux on amd64 and 386 only.
#
# Usage: install.sh [--version vX.Y.Z] [--prefix DIR] [--bin-dir DIR] [--force]
#
#   --version  release tag to install. Default: the latest release.
#   --prefix   directory that receives the `pcc` directory.
#              Default: ${XDG_CONFIG_HOME:-$HOME/.config}
#   --bin-dir  directory that receives the `pcc` link. Default: $HOME/.local/bin
#   --force    install even when this version is already installed.
set -euo pipefail

readonly repo_url="${PCC_REPO_URL:-https://github.com/filmil/private-code-comments}"

version=""
prefix="${XDG_CONFIG_HOME:-${HOME}/.config}"
bin_dir="${HOME}/.local/bin"
force=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version) version="${2:?--version needs a value}"; shift 2 ;;
    --prefix) prefix="${2:?--prefix needs a value}"; shift 2 ;;
    --bin-dir) bin_dir="${2:?--bin-dir needs a value}"; shift 2 ;;
    --force) force=1; shift ;;
    -h|--help) sed -n '2,/^set -euo/p' "$0" | sed '$d; s/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

for tool in curl tar sha256sum realpath; do
  if ! command -v "${tool}" >/dev/null; then
    echo "missing required tool: ${tool}" >&2
    exit 1
  fi
done

case "$(uname -s)" in
  Linux) os="linux" ;;
  *) echo "no release for operating system $(uname -s)" >&2; exit 1 ;;
esac
case "$(uname -m)" in
  x86_64|amd64) arch="amd64" ;;
  i386|i486|i586|i686) arch="386" ;;
  *) echo "no release for machine type $(uname -m)" >&2; exit 1 ;;
esac

if [[ -z "${version}" ]]; then
  # The "latest" page redirects to the page of the newest tag.
  latest_url="$(curl -fsSLI -o /dev/null -w '%{url_effective}' "${repo_url}/releases/latest")"
  version="${latest_url##*/}"
  if [[ "${version}" != v* ]]; then
    echo "could not find the latest release from ${latest_url}" >&2
    exit 1
  fi
fi

# Absolute paths, so that the link works from every directory, and a second
# run finds the first one's result.
prefix="$(realpath -m "${prefix}")"
bin_dir="$(realpath -m "${bin_dir}")"
readonly prefix bin_dir

readonly dest="${prefix}/pcc"
readonly version_file="${dest}/.installed-version"

if [[ -z "${force}" && -x "${dest}/bin/pcc" && -f "${version_file}" \
      && "$(cat "${version_file}")" == "${version}" \
      && "$(readlink -f "${bin_dir}/pcc" 2>/dev/null)" == "$(readlink -f "${dest}/bin/pcc")" ]]; then
  echo "pcc ${version} is already installed in ${dest}"
  exit 0
fi

if [[ -d "${bin_dir}/pcc" && ! -L "${bin_dir}/pcc" ]]; then
  echo "${bin_dir}/pcc is a directory; move it away first" >&2
  exit 1
fi

readonly archive="pcc-${version}-${os}-${arch}.tar.gz"
readonly base_url="${repo_url}/releases/download/${version}"

mkdir -p "${prefix}" "${bin_dir}"
# The work directory is next to the destination, so the final move is a rename.
work="$(mktemp -d "${prefix}/.pcc-install.XXXXXX")"
readonly work
# Puts the old install back if the run stops in the middle of the swap.
cleanup() {
  if [[ -e "${work}/old" && ! -e "${dest}" ]]; then
    mv "${work}/old" "${dest}" || {
      echo "the previous install is kept in ${work}/old" >&2
      return
    }
  fi
  rm -rf "${work}"
}
trap cleanup EXIT

echo "downloading ${base_url}/${archive}"
curl -fsSL -o "${work}/${archive}" "${base_url}/${archive}"
curl -fsSL -o "${work}/SHA256SUMS" "${base_url}/SHA256SUMS"

# Check this archive's line only; the name must match exactly.
awk -v f="${archive}" 'NF == 2 && ($2 == f || $2 == "*" f)' \
  "${work}/SHA256SUMS" > "${work}/SHA256SUMS.one"
if [[ "$(wc -l < "${work}/SHA256SUMS.one")" != 1 ]]; then
  echo "SHA256SUMS has no single entry for ${archive}" >&2
  exit 1
fi
(cd "${work}" && sha256sum --check --quiet SHA256SUMS.one)

mkdir "${work}/unpack"
tar -xzf "${work}/${archive}" -C "${work}/unpack"
if [[ ! -x "${work}/unpack/pcc/bin/pcc" ]]; then
  echo "the archive has no pcc/bin/pcc" >&2
  exit 1
fi
echo "${version}" > "${work}/unpack/pcc/.installed-version"

# Swap the new directory in. The old one is removed only after the swap;
# `cleanup` restores it if the swap fails.
if [[ -e "${dest}" || -L "${dest}" ]]; then
  mv "${dest}" "${work}/old"
fi
mv "${work}/unpack/pcc" "${dest}"
ln -sfn "${dest}/bin/pcc" "${bin_dir}/pcc"

echo "installed pcc ${version}:"
echo "  plugin: ${dest}"
echo "  binary: ${bin_dir}/pcc -> ${dest}/bin/pcc"
