#!/usr/bin/env bash
# The quality gate entry point: tests every Odin package under src/,
# runs the plugin's Lua specs, and then builds the release binary. A
# fresh clone runs scripts/setup-toolchain.sh once, then this. The specs
# need busted for Lua 5.1, micro's dialect:
#   luarocks --lua-version 5.1 --local install busted
set -euo pipefail

repository_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
odin="${repository_root}/toolchain/odin/odin"

if [[ ! -x "${odin}" ]]; then
    echo "Odin toolchain missing; run scripts/setup-toolchain.sh first" >&2
    exit 1
fi

mkdir -p "${repository_root}/tmp"

vet_flags=(-vet -strict-style -warnings-as-errors)

exit_status=0
while IFS= read -r package_directory; do
    echo "== ${package_directory}"
    "${odin}" test "${package_directory}" \
        -collection:bookshelf="${repository_root}/src" \
        -out:"${repository_root}/tmp/test_binary" \
        "${vet_flags[@]}" || exit_status=1
done < <(find "${repository_root}/src" -name '*.odin' -printf '%h\n' | sort -u)

echo "== spec"
# luarocks --local installs to ~/.luarocks/bin, which is often not on PATH.
busted="$(command -v busted || true)"
if [[ -z "${busted}" && -x "${HOME}/.luarocks/bin/busted" ]]; then
    busted="${HOME}/.luarocks/bin/busted"
fi
if [[ -z "${busted}" ]]; then
    echo "busted missing; install it with: luarocks --lua-version 5.1 --local install busted" >&2
    exit_status=1
else
    (cd "${repository_root}" && "${busted}" spec/) || exit_status=1
fi

echo "== build"
"${repository_root}/scripts/build.sh" || exit_status=1

exit "${exit_status}"
