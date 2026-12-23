#!/usr/bin/env bash
# Maintains this personal fork.
#
#   main  is upstream's latest published nightly, which has been tested and packaged there.
#         Never commit to it.
#   t4    is main plus our patches: one commit each, with a `Patch-Id: <slug>` trailer.
#
#   scripts/t4.sh sync     Rebase t4 onto the latest nightly, check it, push both branches.
#   scripts/t4.sh build    Build the desktop app into release/.
#   scripts/t4.sh patches  List the patches we carry.
#   scripts/t4.sh exec …   Run a command in the dev shell, e.g. `exec vp run dev`.
#
# To change a patch, amend its commit (`git commit --fixup` + `git rebase --autosquash main`).
# A failed sync leaves t4 as it was. Exit codes: 2 conflict, 3 checks failed.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

# Node, pnpm and Rust come from the dev shell in nix/.
if [[ -z "${T4_SHELL:-}" ]]; then
  exec nix develop path:./nix --command "$PWD/scripts/t4.sh" "$@"
fi
export PATH="$PWD/node_modules/.bin:$PATH"

sync() {
  if [[ "$(git branch --show-current)" != t4 || -n "$(git status --porcelain)" ]]; then
    echo "Sync needs t4 checked out with a clean tree." >&2
    exit 1
  fi
  local before nightly
  before="$(git rev-parse HEAD)"
  nightly="$(git ls-remote --tags --refs --sort=-v:refname upstream 'v*-nightly.*' |
    sed -n '1s|.*refs/tags/||p')"
  [[ -n "$nightly" ]] || { echo "Upstream has no nightly tags." >&2; exit 1; }
  git fetch --quiet --no-tags upstream "refs/tags/$nightly:refs/tags/$nightly"
  git fetch --quiet origin
  # Upstream's newest nightly can be older than main when main was set by hand.
  if git merge-base --is-ancestor "$nightly" main && git merge-base --is-ancestor main t4; then
    git push --quiet origin main
    git push --quiet --force-with-lease origin t4
    echo "Nothing newer than $nightly."
    return
  fi
  git merge-base --is-ancestor main "$nightly" ||
    { echo "main is not an ancestor of $nightly." >&2; exit 1; }
  git branch --force main "$nightly"

  if ! git -c rerere.enabled=true -c rerere.autoUpdate=true rebase --quiet main; then
    echo "Conflict while applying: $(git log -1 --format=%s REBASE_HEAD)" >&2
    git diff --name-only --diff-filter=U >&2
    git rebase --abort
    exit 2
  fi

  if ! { pnpm install --frozen-lockfile --silent && vp run check:changed main; }; then
    git reset --quiet --keep "$before"
    echo "Checks failed on the rebased patches. t4 is back at ${before:0:10}." >&2
    exit 3
  fi

  git push --quiet origin main
  git push --quiet --force-with-lease origin t4
  echo "t4 is $(git rev-list --count main..t4) patches on $nightly."
}

case "${1:-}" in
  sync) sync ;;
  build)
    pnpm install --frozen-lockfile --silent
    # Upstream's public identifiers; without them the app has no T3 Connect sign-in.
    [[ -f .env ]] || cp .env.example .env
    # The nightly's own version, so the app matches servers on that nightly.
    T3CODE_DESKTOP_VERSION="$(git tag --list 'v*-nightly.*' --sort=-v:refname | sed -n '1s/^v//p')"
    export T3CODE_DESKTOP_VERSION
    vp run dist:desktop:dmg:arm64
    ls -lh "release/"*"$T3CODE_DESKTOP_VERSION"*.dmg
    ;;
  patches) git log --reverse --format='%h %(trailers:key=Patch-Id,valueonly,separator=%x2C)%x09%s' main..t4 ;;
  exec)
    shift
    "$@"
    ;;
  *)
    sed -n '2,15s/^# \{0,1\}//p' "${BASH_SOURCE[0]}"
    exit 1
    ;;
esac
