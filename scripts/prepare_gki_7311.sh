#!/bin/bash
# Only run in a separate test checkout. The EXP3 tree also uses src/common.
set -euo pipefail
cd "$(dirname "$0")/.."
ack=eeb97cbfb69f326d2a90a3de6db6b4c7a95b3bf7
stable=5e357b17c0c27529e0b1b9f1cf9abac3050b4d6f
base=40e644b33189a8a592e6f3cb6518867a53099b29
if [ ! -e src/common ]; then
    git init -q -b test-7.3.11 src/common
    git -C src/common remote add origin https://android.googlesource.com/kernel/common
fi
cd src/common
test "$(git branch --show-current)" = test-7.3.11
test -z "$(git status --porcelain)"
if ! git rev-parse --verify -q HEAD >/dev/null; then
    git fetch --depth=2 --no-tags origin "$ack:refs/heads/ack-base" "$stable:refs/heads/stable-tip"
    git switch -c test-7.3.11 ack-base
fi
test "$(git rev-parse HEAD)" = "$ack"
# The second parent of this ACK merge is on v7.3.11's stable lineage.
# A depth-two clone lacks the connecting history, so use the verified base.
test "$(git rev-parse "$ack^2")" = "$base"
# Start with ACK for conflicting hunks only. Binder already emits the
# completion event and restores priority there. Reconcile the other 17
# files with the reviewed delta. Reject changes to the automatic merge.
auto=$(git merge-tree --write-tree -Xours --merge-base="$base" "$ack" "$stable")
test "$auto" = 8b0543376f1b1620c24ce8e517b2318217ed0f92
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
export GIT_INDEX_FILE="$temp/index"
git read-tree "$auto"
git apply --cached ../../scripts/ack-7311-merge.patch
result=$(git write-tree)
unset GIT_INDEX_FILE
test "$result" = e8f8d2117edbd421733d58027909afcc1d0cadce
export GIT_AUTHOR_DATE="$(git show -s --format=%cI "$stable")"
export GIT_COMMITTER_DATE="$GIT_AUTHOR_DATE"
commit=$(git -c user.name=op13-local -c user.email=op13@localhost commit-tree "$result" \
    -p "$ack" -p "$stable" -m 'Merge Linux v7.3.11 into Android 18 ACK for local GKI testing')
git merge --ff-only "$commit" --quiet
# Upstream 493daf5bf2b9 fixes the writable debugfs client enabled by ACK.
git -c user.name=op13-local -c user.email=op13@localhost am --committer-date-is-author-date ../../scripts/ack-7311-icc.patch
test "$(git rev-parse HEAD^{tree})" = 02acd9f48d89ea3de6ece4e01214f010626d5622
# Merge the 5 commits on android18-7.3 ahead of android18-7.3-lts (a382fd8665):
# pkvm MMIO fallback fix, pixel symbol list, count_shadow_nodes hook,
# SWP_SYNCHRONOUS_IO read/write split, and swapon() vendor hook.
ack_latest=a382fd8665382458f59ac1c6ab4bc77c881d5930
git fetch --depth=12 --no-tags origin "$ack_latest:refs/heads/ack-7.3-latest"
git -c user.name=op13-local -c user.email=op13@localhost cherry-pick \
    0728f378db a6b4fa16ef d636a8a8f9 e840d93fc1 a382fd8665
test "$(git rev-parse HEAD^{tree})" = bd74e0225639a48df0bbb7dd7ce2ca0e0818f0c9
git show -s --format='%H %T %s'
