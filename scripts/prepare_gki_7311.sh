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
# Fetch the eleven android18-7.3 commits and the first one's parent.
# Keep the original five-commit tree as an intermediate checkpoint.
ack_latest=af63e347589d2845d9db5a2775388cdc966b2a12
git fetch --depth=12 --no-tags origin "$ack_latest:refs/heads/ack-7.3-latest"
git -c user.name=op13-local -c user.email=op13@localhost cherry-pick \
    0728f378db9f55091010ca4d7960ee8040752a65 \
    a6b4fa16ef986108aded7a4cef04573835b680c1 \
    d636a8a8f91ed4b06def84ca9352223a0113a79b \
    e840d93fc1152ed21d67d534905d8659bd2182fb \
    a382fd8665382458f59ac1c6ab4bc77c881d5930
test "$(git rev-parse HEAD^{tree})" = bd74e0225639a48df0bbb7dd7ce2ca0e0818f0c9
# Firmware paths, rwsem trylock, idle balancing, kvmalloc, slab and nanosleep.
git -c user.name=op13-local -c user.email=op13@localhost cherry-pick \
    a4e36ef34ef99b899c42379f9ac3dae17bd37329 \
    5ec087b5755c985a631f61425f24168ff812450f \
    0502fec0a7fd652769b41a585431c4c8f4fece2b \
    7477ed2954e7b1958868b4f6428ae4358aeff0f7 \
    34bbe022ab9238fcd429da558a73b7db792dae21 \
    "$ack_latest"
test "$(git rev-parse HEAD^{tree})" = 4788aa775571eec24e297525193cf89fd848d262
# 按锁定的 stable-queue series 完整合入 38 笔候选修复，保持 7.3.11。
git apply --index --verbose ../../scripts/ack-7311-stable-queue.patch
git -c user.name=op13-local -c user.email=op13@localhost commit --quiet \
    -m "合入 Linux 7.3.11 稳定候选队列（38 笔）"
test "$(git rev-parse HEAD^{tree})" = 58100c8ee9f03e1b92dc2a0473f8d450d528aa9d
git show -s --format='%H %T %s'
