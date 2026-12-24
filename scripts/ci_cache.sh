#!/bin/bash
# ci_cache.sh <pull|push|init>: Persistent Clang ccache & host-tools cloud cache backed by a dedicated
# GitHub repository (Wcoom/op13_kernel_6.18_cache).
#
# Architecture (zero Git history bloat, zero 100 MiB file limit, content-addressed merge & dedup):
# - 16 orphan shard branches `bucket-0`..`bucket-f`: each holds a single orphan commit containing
#   45 MiB tar chunks (`bucket-<b>.tar.part.*`) of `.ccache/<b>` (ccache files are already zstd-compressed).
# - `host-tools` orphan branch: prebuilt `pahole` 1.30 + `bindgen` 0.72.1 (`host-tools.tar.zst`).
# - `meta` orphan branch: `manifest.json` storing per-bucket SHA-256 content fingerprints, compiler version,
#   and update metadata so unchanged buckets are skipped on upload.
#
# Merge & deduplication on `push`:
# 1. Re-fetches remote `meta/manifest.json` right before upload to detect concurrent/prior updates.
# 2. For any bucket whose remote fingerprint changed since `pull`, pulls that remote bucket into staging
#    and merges it into local `.ccache/<b>` via `cp -rn` (ccache object paths are content hashes, so
#    duplicate entries are automatically deduplicated while unique objects from both runs are preserved).
# 3. Removes stale temp files and runs `ccache --cleanup` to compact stats & enforce `CI_CCACHE_MAXSIZE`.
# 4. Computes deterministic per-bucket fingerprints and ONLY pushes buckets whose content changed.
#
# Authentication:
# - In GitHub Actions: set `CACHE_REPO_SSH_KEY` (read/write Deploy Key for `CACHE_REPO`).
# - Locally: falls back to HTTPS (`https://github.com/<CACHE_REPO>.git`) using git/gh credentials.
set -euo pipefail

CMD=${1:?usage: ci_cache.sh <pull|push|init>}
ROOT=$(cd "$(dirname "$0")/.." && pwd)
CACHE_REPO=${CACHE_REPO:-Wcoom/op13_kernel_6.18_cache}
CCACHE_DIR=${CCACHE_DIR:-$ROOT/.ccache}
HOST_TOOLS_DIR=${HOST_TOOLS_DIR:-$HOME/host-tools}
CI_CCACHE_MAXSIZE=${CI_CCACHE_MAXSIZE:-3.5G}
CHUNK_SIZE=${CI_CACHE_CHUNK_SIZE:-45M}
PARALLEL_JOBS=${CI_CACHE_JOBS:-6}
BUCKETS=(0 1 2 3 4 5 6 7 8 9 a b c d e f)

WORK=$(mktemp -d "${TMPDIR:-/tmp}/op13-ci-cache.XXXXXX")
cleanup() {
	rm -rf "$WORK"
}
trap cleanup EXIT

if [ -n "${CACHE_REPO_SSH_KEY:-}" ]; then
	SSH_KEY="$WORK/deploy_key"
	printf '%s\n' "$CACHE_REPO_SSH_KEY" > "$SSH_KEY"
	chmod 600 "$SSH_KEY"
	export GIT_SSH_COMMAND="ssh -i $SSH_KEY -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new -o BatchMode=yes"
	REMOTE_URL="git@github.com:${CACHE_REPO}.git"
else
	REMOTE_URL=${CACHE_REPO_URL:-"https://github.com/${CACHE_REPO}.git"}
fi

export GIT_TERMINAL_PROMPT=0

git_retry() {
	local n
	for n in 1 2 3; do
		if "$@"; then
			return 0
		fi
		sleep $((n * 3))
	done
	return 1
}

fetch_branch_dir() {
	local branch=$1 dest=$2
	rm -rf "$dest"
	mkdir -p "$dest"
	git -C "$dest" init -q
	git -C "$dest" remote add origin "$REMOTE_URL"
	if ! git_retry git -C "$dest" fetch -q --depth 1 --no-tags origin "refs/heads/$branch" 2>/dev/null; then
		rm -rf "$dest"
		return 1
	fi
	git -C "$dest" -c advice.detachedHead=false checkout -q FETCH_HEAD
	return 0
}

push_orphan_dir() {
	local branch=$1 src=$2 msg=$3
	git -C "$src" init -q
	git -C "$src" checkout -q --orphan "$branch"
	git -C "$src" add -A
	git -C "$src" -c user.name="op13-ci-cache" -c user.email="ci-cache@noreply.local" commit -q -m "$msg"
	git -C "$src" remote add origin "$REMOTE_URL"
	git_retry git -C "$src" push -q --force origin "HEAD:refs/heads/$branch"
}

bucket_fingerprint() {
	local bdir=$1
	[ -d "$bdir" ] || { echo ""; return; }
	# Deterministic fingerprint over sorted cache object paths + sizes (excluding transient stats/lock files)
	(cd "$bdir" && find . -type f ! -name 'stats' ! -name 'lock' ! -name '*.tmp*' -printf '%P\t%s\n' 2>/dev/null | LC_ALL=C sort) \
		| sha256sum | awk '{print $1}'
}

json_get_bucket_fp() {
	local file=$1 bucket=$2
	[ -f "$file" ] || { echo ""; return; }
	python3 -I - "$file" "$bucket" <<'PY'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
    print(d.get("buckets", {}).get(sys.argv[2], {}).get("fingerprint", ""))
except Exception:
    print("")
PY
}

json_get_key() {
	local file=$1 key=$2
	[ -f "$file" ] || { echo ""; return; }
	python3 -I - "$file" "$key" <<'PY'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
    v = d.get(sys.argv[2], "")
    print(v if isinstance(v, str) else "")
except Exception:
    print("")
PY
}

init_readme() {
	local d="$WORK/readme"
	mkdir -p "$d"
	cat > "$d/README.md" <<'EOF'
# op13_kernel_6.18 Cloud Build Cache

Dedicated persistent cache repository for `Wcoom/op13_kernel_6.18` GitHub Actions builds (Clang `r596125` `ccache` shards + `host-tools`).

## Layout
- `meta`: `manifest.json` tracking per-bucket content fingerprints, compiler version, and cache stats.
- `bucket-0` .. `bucket-f`: 16 single-commit orphan branches storing split 45 MiB tar chunks of `.ccache/{0..f}` (no Git history bloat).
- `host-tools`: single-commit orphan branch storing prebuilt `pahole` 1.30 + `bindgen` 0.72.1 for Ubuntu 24.04 x86_64.

Managed automatically by `scripts/ci_cache.sh`.
EOF
	push_orphan_dir main "$d" "chore: initialize cache repository README"
	echo "ci_cache: initialized main branch on $CACHE_REPO"
}

do_pull() {
	mkdir -p "$CCACHE_DIR"
	local meta_dir="$WORK/meta"
	if ! fetch_branch_dir meta "$meta_dir" || [ ! -f "$meta_dir/manifest.json" ]; then
		echo "ci_cache: remote cache empty (no meta/manifest.json on $CACHE_REPO); starting cold"
		return 0
	fi
	cp "$meta_dir/manifest.json" "$CCACHE_DIR/.remote-manifest.json"
	echo "ci_cache: found remote manifest on $CACHE_REPO (compiler: $(json_get_key "$meta_dir/manifest.json" compiler), updated: $(json_get_key "$meta_dir/manifest.json" updated_at))"

	# Pull host-tools if present and local host-tools lacks pahole or bindgen
	if [ "${CI_CACHE_HOST_TOOLS:-1}" = 1 ] && [ -n "$(json_get_key "$meta_dir/manifest.json" host_tools_sha)" ]; then
		if [ ! -x "$HOST_TOOLS_DIR/bin/pahole" ] || [ ! -x "$HOST_TOOLS_DIR/bin/bindgen" ]; then
			local ht_dir="$WORK/host-tools"
			if fetch_branch_dir host-tools "$ht_dir" && [ -f "$ht_dir/host-tools.tar.zst" ]; then
				mkdir -p "$HOST_TOOLS_DIR"
				tar --zstd -xf "$ht_dir/host-tools.tar.zst" -C "$HOST_TOOLS_DIR"
				echo "ci_cache: restored host-tools into $HOST_TOOLS_DIR"
			fi
		fi
	fi

	# Determine which buckets exist on remote
	local remote_buckets=()
	local b fp
	for b in "${BUCKETS[@]}"; do
		fp=$(json_get_bucket_fp "$meta_dir/manifest.json" "$b")
		[ -n "$fp" ] && remote_buckets+=("$b")
	done
	if [ "${#remote_buckets[@]}" -eq 0 ]; then
		echo "ci_cache: manifest has 0 buckets"
		return 0
	fi

	echo "ci_cache: pulling ${#remote_buckets[@]} ccache buckets in parallel (jobs=$PARALLEL_JOBS)..."
	export REMOTE_URL CCACHE_DIR WORK
	export GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-}"
	export GIT_TERMINAL_PROMPT=0
	printf '%s\n' "${remote_buckets[@]}" | xargs -r -n 1 -P "$PARALLEL_JOBS" bash -c '
		set -euo pipefail
		b=$1
		dest="$WORK/pull-$b"
		mkdir -p "$dest"
		git -C "$dest" init -q
		git -C "$dest" remote add origin "$REMOTE_URL"
		ok=0
		for n in 1 2 3; do
			if git -C "$dest" fetch -q --depth 1 --no-tags origin "refs/heads/bucket-$b" 2>/dev/null; then
				ok=1; break
			fi
			sleep $((n * 2))
		done
		[ "$ok" = 1 ] || { echo "ci_cache: warn: bucket-$b fetch failed" >&2; exit 0; }
		git -C "$dest" -c advice.detachedHead=false checkout -q FETCH_HEAD
		shopt -s nullglob
		parts=("$dest"/bucket-"$b".tar.part.*)
		if [ "${#parts[@]}" -gt 0 ]; then
			cat "${parts[@]}" | tar -xf - -C "$CCACHE_DIR"
		fi
		rm -rf "$dest"
	' _
	if command -v ccache >/dev/null 2>&1; then
		CCACHE_DIR="$CCACHE_DIR" ccache -z >/dev/null 2>&1 || true
		echo "ci_cache: pulled ccache ($(du -sh "$CCACHE_DIR" | cut -f1), $(find "$CCACHE_DIR" -type f | wc -l) files)"
	fi
}

do_push() {
	[ -d "$CCACHE_DIR" ] || { echo "ci_cache: no $CCACHE_DIR to push"; return 0; }
	# Ensure main README exists once
	if ! git ls-remote --heads "$REMOTE_URL" refs/heads/main 2>/dev/null | grep -q refs/heads/main; then
		init_readme
	fi

	# 1. Re-fetch latest remote manifest to merge any concurrent/newer cache objects and deduplicate
	local latest_meta="$WORK/latest-meta"
	local latest_manifest=""
	local pulled_manifest="$CCACHE_DIR/.remote-manifest.json"
	if fetch_branch_dir meta "$latest_meta" && [ -f "$latest_meta/manifest.json" ]; then
		latest_manifest="$latest_meta/manifest.json"
	fi

	local merge_buckets=()
	local b cur_remote pulled_fp
	if [ -n "$latest_manifest" ]; then
		for b in "${BUCKETS[@]}"; do
			cur_remote=$(json_get_bucket_fp "$latest_manifest" "$b")
			pulled_fp=$(json_get_bucket_fp "$pulled_manifest" "$b")
			if [ -n "$cur_remote" ] && [ "$cur_remote" != "$pulled_fp" ]; then
				merge_buckets+=("$b")
			fi
		done
	fi

	if [ "${#merge_buckets[@]}" -gt 0 ]; then
		echo "ci_cache: merging & deduplicating ${#merge_buckets[@]} remote-updated buckets (${merge_buckets[*]})..."
		export REMOTE_URL CCACHE_DIR WORK
		export GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-}"
		export GIT_TERMINAL_PROMPT=0
		printf '%s\n' "${merge_buckets[@]}" | xargs -r -n 1 -P "$PARALLEL_JOBS" bash -c '
			set -euo pipefail
			b=$1
			dest="$WORK/merge-git-$b"
			stage="$WORK/merge-stage-$b"
			mkdir -p "$dest" "$stage"
			git -C "$dest" init -q
			git -C "$dest" remote add origin "$REMOTE_URL"
			if git -C "$dest" fetch -q --depth 1 --no-tags origin "refs/heads/bucket-$b" 2>/dev/null; then
				git -C "$dest" -c advice.detachedHead=false checkout -q FETCH_HEAD
				shopt -s nullglob
				parts=("$dest"/bucket-"$b".tar.part.*)
				if [ "${#parts[@]}" -gt 0 ]; then
					cat "${parts[@]}" | tar -xf - -C "$stage"
					if [ -d "$stage/$b" ]; then
						mkdir -p "$CCACHE_DIR/$b"
						# Content-addressed deduplication: identical hash paths are skipped, unique remote objects merged in
						cp -rn "$stage/$b"/. "$CCACHE_DIR/$b"/ 2>/dev/null || true
					fi
				fi
			fi
			rm -rf "$dest" "$stage"
		' _
	fi

	# 2. Remove transient temp files & run ccache cleanup/deduplication under size cap
	find "$CCACHE_DIR" -type f -name '*.tmp*' -delete 2>/dev/null || true
	if command -v ccache >/dev/null 2>&1; then
		CCACHE_DIR="$CCACHE_DIR" ccache -M "$CI_CCACHE_MAXSIZE" >/dev/null 2>&1 || true
		CCACHE_DIR="$CCACHE_DIR" ccache --cleanup >/dev/null 2>&1 || true
		echo "ci_cache: post-merge cleanup complete ($(du -sh "$CCACHE_DIR" | cut -f1), max=$CI_CCACHE_MAXSIZE)"
	fi

	# 3. Compute deterministic per-bucket fingerprints and identify changed buckets only
	local changed_buckets=()
	local new_fps_file="$WORK/new_fps.tsv"
	: > "$new_fps_file"
	local local_fp files_n bytes_n
	for b in "${BUCKETS[@]}"; do
		if [ ! -d "$CCACHE_DIR/$b" ]; then
			continue
		fi
		local_fp=$(bucket_fingerprint "$CCACHE_DIR/$b")
		[ -n "$local_fp" ] || continue
		files_n=$(find "$CCACHE_DIR/$b" -type f ! -name 'stats' ! -name 'lock' ! -name '*.tmp*' | wc -l)
		bytes_n=$(du -sb "$CCACHE_DIR/$b" | awk '{print $1}')
		printf '%s\t%s\t%s\t%s\n' "$b" "$local_fp" "$files_n" "$bytes_n" >> "$new_fps_file"
		cur_remote=$(json_get_bucket_fp "$latest_manifest" "$b")
		if [ "$local_fp" != "$cur_remote" ]; then
			changed_buckets+=("$b")
		fi
	done

	local skipped=$(( $(wc -l < "$new_fps_file") - ${#changed_buckets[@]} ))
	echo "ci_cache: ${#changed_buckets[@]} buckets changed, $skipped unchanged (skipped via dedup fingerprint)"

	# 4. Push changed buckets in parallel (orphan commits, 45 MiB chunks)
	if [ "${#changed_buckets[@]}" -gt 0 ]; then
		export REMOTE_URL CCACHE_DIR WORK CHUNK_SIZE
		export GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-}"
		export GIT_TERMINAL_PROMPT=0
		printf '%s\n' "${changed_buckets[@]}" | xargs -r -n 1 -P 4 bash -c '
			set -euo pipefail
			b=$1
			pdir="$WORK/push-$b"
			mkdir -p "$pdir"
			tar --sort=name --exclude="stats" --exclude="lock" --exclude="*.tmp*" \
				-cf - -C "$CCACHE_DIR" "$b" | split -b "$CHUNK_SIZE" -d -a 3 - "$pdir/bucket-$b.tar.part."
			git -C "$pdir" init -q
			git -C "$pdir" checkout -q --orphan "bucket-$b"
			git -C "$pdir" add -A
			git -C "$pdir" -c user.name="op13-ci-cache" -c user.email="ci-cache@noreply.local" \
				commit -q -m "cache: update bucket-$b ($(du -sh "$pdir" | cut -f1))"
			git -C "$pdir" remote add origin "$REMOTE_URL"
			ok=0
			for n in 1 2 3; do
				if git -C "$pdir" push -q --force origin "HEAD:refs/heads/bucket-$b"; then
					ok=1; break
				fi
				sleep $((n * 3))
			done
			[ "$ok" = 1 ] || { echo "ci_cache: ERROR pushing bucket-$b" >&2; exit 1; }
			echo "ci_cache: pushed bucket-$b ($(ls "$pdir"/bucket-"$b".tar.part.* | wc -l) chunks, $(du -sh "$pdir" | cut -f1))"
			rm -rf "$pdir"
		' _
	fi

	# 5. Push host-tools (pahole + bindgen) if changed and built for CI/Linux x86_64
	local host_tools_sha
	host_tools_sha=$(json_get_key "$latest_manifest" host_tools_sha)
	if [ "${CI_CACHE_HOST_TOOLS:-1}" = 1 ] && [ -x "$HOST_TOOLS_DIR/bin/pahole" ] && [ -x "$HOST_TOOLS_DIR/bin/bindgen" ]; then
		local cur_ht_sha
		cur_ht_sha=$( (cd "$HOST_TOOLS_DIR" && find bin lib -type f 2>/dev/null | LC_ALL=C sort | xargs -r sha256sum) | sha256sum | awk '{print $1}' )
		if [ -n "$cur_ht_sha" ] && [ "$cur_ht_sha" != "$host_tools_sha" ]; then
			local ht_push="$WORK/push-host-tools"
			mkdir -p "$ht_push"
			tar --sort=name --zstd -cf "$ht_push/host-tools.tar.zst" -C "$HOST_TOOLS_DIR" .
			push_orphan_dir host-tools "$ht_push" "cache: update host-tools ($cur_ht_sha)"
			host_tools_sha="$cur_ht_sha"
			echo "ci_cache: pushed host-tools ($(du -sh "$ht_push/host-tools.tar.zst" | cut -f1))"
		fi
	fi

	# 6. Update meta/manifest.json if anything changed
	if [ "${#changed_buckets[@]}" -gt 0 ] || [ "$host_tools_sha" != "$(json_get_key "$latest_manifest" host_tools_sha)" ] || [ -z "$latest_manifest" ]; then
		local meta_push="$WORK/push-meta"
		mkdir -p "$meta_push"
		local compiler_ver="${CI_CACHE_COMPILER:-$(clang --version 2>/dev/null | head -1 || echo "clang-r596125")}"
		python3 -I - "$new_fps_file" "$meta_push/manifest.json" "$compiler_ver" "$CI_CCACHE_MAXSIZE" "$host_tools_sha" <<'PY'
import datetime, json, sys
fps_file, out_path, compiler, maxsize, ht_sha = sys.argv[1:6]
buckets = {}
total_files = 0
total_bytes = 0
with open(fps_file) as f:
    for line in f:
        b, fp, files_n, bytes_n = line.strip().split("\t")
        buckets[b] = {"fingerprint": fp, "files": int(files_n), "bytes": int(bytes_n)}
        total_files += int(files_n)
        total_bytes += int(bytes_n)
manifest = {
    "schema": 1,
    "compiler": compiler,
    "ccache_maxsize": maxsize,
    "host_tools_sha": ht_sha,
    "total_files": total_files,
    "total_bytes": total_bytes,
    "updated_at": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "buckets": buckets,
}
with open(out_path, "w") as out:
    json.dump(manifest, out, indent=2, sort_keys=True)
    out.write("\n")
PY
		push_orphan_dir meta "$meta_push" "cache: update manifest (${#changed_buckets[@]} buckets updated)"
		cp "$meta_push/manifest.json" "$CCACHE_DIR/.remote-manifest.json"
		echo "ci_cache: updated meta/manifest.json on $CACHE_REPO"
	else
		echo "ci_cache: no cache changes; remote manifest already up to date"
	fi
}

case "$CMD" in
	init) init_readme ;;
	pull) do_pull ;;
	push) do_push ;;
	*) echo "usage: ci_cache.sh <pull|push|init>" >&2; exit 2 ;;
esac
