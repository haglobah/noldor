# Removes the git worktrees in ~/projects that nobody visited lately, and
# strips the regenerable outputs from the stale ones it keeps. See
# ./projects-housekeeping.nix for why and when.
#
# Nothing is lost with a worktree: what git does not have of it is first put
# where it comes back from (Flow brings a removed worktree's dev server back
# on a reload of its tab: the worktree made again on its branch, with the
# files kept of it):
#   uncommitted changes       committed on its branch ("WIP: …"; a detached
#                             HEAD gets the branch kept/<worktree>)
#   commits on no remote      stay on that branch: branches are never deleted
#   ignored files of its own  must be in Flow's keep of one of its dev servers
#                             ($KEPT/<server>/files.tar.gz, as they are now);
#                             else the worktree stays, without its
#                             regenerable outputs
#
# Usage: projects-housekeeping [--dry-run]
# Environment: PROJECTS (default ~/projects), STALE_DAYS (default 3),
# SERVERS_JSON (hotlustre's preview/servers.json, optional; its run/ and
# kept/ are beside it).

dry=
[ "${1:-}" = --dry-run ] && dry=1
projects=${PROJECTS:-$HOME/projects}
days=${STALE_DAYS:-3}
servers=${SERVERS_JSON:-}
preview=${servers:+$(dirname "$servers")}
# Untracked files are committed with the rest up to this size; more is no leftover work (a dump, a video).
max_untracked=$((50 * 1024 * 1024))

# Ignored paths (by any of their components) that a build or an install makes
# again. Every other ignored file must be identical to the main checkout's
# copy (.env.local, copied in when the worktree was made) for the worktree
# to go; otherwise it is kept and only these are deleted.
regenerable='^(node_modules|dist|dev-dist|build|_build|\.astro|\.next|\.vercel|\.svelte-kit|\.turbo|\.cache|\.parcel-cache|\.vite|\.direnv|\.ruff_cache|\.mypy_cache|\.pytest_cache|__pycache__|coverage|test-results|playwright-report|\.test-data.*|\.tmp|tsconfig\.tsbuildinfo|next-env\.d\.ts)$'

# A path one of whose components is a regenerable output (a cache's own files are listed one by one).
is_regenerable() {
  local part IFS=/
  for part in $1; do
    [[ ! "$part" =~ $regenerable ]] || return 0
  done
  return 1
}

run() {
  if [ -n "$dry" ]; then echo "  would: $*"; else "$@"; fi
}

# The directories processes run in, to leave alone a worktree in use (a dev
# server, an agent's shell, an editor).
cwds=$(for p in /proc/[0-9]*/cwd; do readlink "$p" 2>/dev/null || true; done | sort -u)
in_use() {
  printf '%s\n' "$cwds" | grep -qxF "$1" || printf '%s\n' "$cwds" | grep -qF "$1/"
}

# Touched in the last $days days: a file outside node_modules, or HEAD and
# its reflog (a commit, a checkout, a reset). Not the index or the git dir
# itself: every `git status` (Flow scans them) rewrites those.
touched() {
  [ -n "$(find "$1" \( -name node_modules -o -name .git \) -prune -o -mtime "-$days" -print -quit 2>/dev/null)" ] ||
    [ -n "$(find "$2/HEAD" "$2/logs/HEAD" -mtime "-$days" -print 2>/dev/null)" ]
}

# The dev servers of Flow's preview pane whose directory is in worktree $1.
servers_in() {
  [ -n "$servers" ] && [ -f "$servers" ] || return 0
  jq -r --arg a "$1" --arg h "$HOME" \
    '.servers[]? | select(.dir != null) | (.dir | sub("^~"; $h)) as $d | select($d == $a or ($d | startswith($a + "/"))) | .name' "$servers"
}

# Its preview was looked at in the last $days days (Flow's clock of each dev
# server, run/<name>.used: the last page it was asked for).
visited() {
  local name
  for name in $(servers_in "$1"); do
    [ -z "$(find "$preview/run/$name.used" -mtime "-$days" -print 2>/dev/null)" ] || return 0
  done
  return 1
}

drop_server_entries() {
  local wt=$1 tmp
  [ -n "$(servers_in "$wt")" ] || return 0
  if [ -n "$dry" ]; then
    echo "  would: drop its dev servers from $servers ($(servers_in "$wt" | tr '\n' ' '))"
    return 0
  fi
  tmp=$(mktemp "$servers.XXXXXX")
  jq --arg a "$wt" --arg h "$HOME" \
    '.servers |= map(select(.dir == null or ((.dir | sub("^~"; $h)) as $d | ($d != $a and ($d | startswith($a + "/") | not)))))' "$servers" >"$tmp"
  chmod --reference="$servers" "$tmp"
  mv "$tmp" "$servers"
}

# Whether Flow's keep of one of its dev servers has the worktree's ($1) own
# files (the rest: paths in it) as they are now: all of them in its
# files.tar.gz, none changed since that was made.
keep_has() {
  local wt=$1 f at ref list path ok
  shift
  [ -n "$preview" ] || return 1
  for f in "$preview"/kept/*/server.json; do
    [ -f "$f" ] && [ -f "$(dirname "$f")/files.tar.gz" ] || continue
    at=$(jq -r --arg t "$wt" 'select(.files.top == $t and (.files.skipped | length) == 0) | .files.at' "$f" 2>/dev/null) || continue
    [ -n "$at" ] || continue
    ref=$(mktemp)
    touch -d "@$((at / 1000))" "$ref"
    list=$(tar -tzf "$(dirname "$f")/files.tar.gz" 2>/dev/null || true)
    ok=1
    for path in "$@"; do
      printf '%s\n' "$list" | grep -qxF -e "$path" -e "$path/" || ok=
      [ -z "$(find "$wt/$path" -newer "$ref" -print -quit 2>/dev/null)" ] || ok=
    done
    rm -f "$ref"
    [ -z "$ok" ] || return 0
  done
  return 1
}

# Puts what only the worktree ($1, named $2) has of its work on a branch:
# uncommitted changes are committed; a detached HEAD whose commits no branch
# or remote has gets the branch kept/<name>. Says the branch.
save_work() {
  local wt=$1 name=$2 branch new=
  branch=$(git -C "$wt" branch --show-current)
  if [ -z "$branch" ]; then
    [ -n "$3" ] || [ -z "$(git -C "$wt" for-each-ref --count=1 --contains HEAD refs/heads refs/remotes)" ] || return 0
    branch=kept/$name
    while git -C "$wt" rev-parse -q --verify "refs/heads/$branch" >/dev/null; do branch=$branch-$(date +%s); done
    new=1
  fi
  if [ -n "$dry" ]; then
    [ -z "$new$3" ] || echo "  would: ${new:+make branch $branch; }${3:+commit its uncommitted changes on $branch}"
    return 0
  fi
  [ -z "$new" ] || git -C "$wt" switch -q -c "$branch" || return 1
  if [ -n "$3" ]; then
    git -C "$wt" add -A || return 1
    git -C "$wt" -c commit.gpgsign=false commit -q --no-verify \
      -m "WIP: uncommitted changes left in $name (projects-housekeeping, $(date +%F))" || return 1
  fi
  echo "  its work is on branch $branch ($(git -C "$wt" rev-parse --short HEAD))"
}

removed=0
kept=()
mains=()
for wt in "$projects"/*; do
  # Linked worktrees only: their .git is a file. Main clones are never touched.
  [ -f "$wt/.git" ] || continue
  common=$(git -C "$wt" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || continue
  gitdir=$(git -C "$wt" rev-parse --absolute-git-dir 2>/dev/null) || continue
  main=$(dirname "$common")
  [ -d "$main" ] && [ "$main" != "$wt" ] || continue
  name=$(basename "$wt")

  if in_use "$wt" || touched "$wt" "$gitdir" || visited "$wt"; then continue; fi
  mains+=("$main")

  reasons=()
  dirty=
  [ -z "$(git -C "$wt" status --porcelain 2>/dev/null)" ] || dirty=1
  if [ -n "$dirty" ]; then
    untracked=$(cd "$wt" && git ls-files --others --exclude-standard -z | du -cb --files0-from=- 2>/dev/null | tail -n1 | cut -f1)
    [ "${untracked:-0}" -le "$max_untracked" ] || reasons+=("untracked files of $((untracked / 1024 / 1024)) MB: not committed for it")
  fi

  regen=()
  unique=()
  while IFS= read -r -d '' entry; do
    [ "${entry:0:2}" = "!!" ] || continue
    path=${entry:3}
    path=${path%/}
    if is_regenerable "$path"; then
      regen+=("$path")
    elif ! diff -rq "$wt/$path" "$main/$path" >/dev/null 2>&1; then
      unique+=("$path")
    fi
  done < <(git -C "$wt" status --porcelain=v1 -z --ignored=matching --untracked-files=normal 2>/dev/null)
  if [ ${#unique[@]} -gt 0 ] && ! keep_has "$wt" "${unique[@]}"; then
    reasons+=("ignored files of its own, in no keep of Flow's: ${unique[*]}")
  fi

  if [ ${#reasons[@]} = 0 ]; then
    echo "remove $name"
    if save_work "$wt" "$name" "$dirty"; then
      drop_server_entries "$wt"
      run git -C "$main" worktree remove --force "$wt"
      removed=$((removed + 1))
      continue
    fi
    reasons+=("its uncommitted changes could not be committed")
  fi
  kept+=("$name ($(IFS=';'; echo "${reasons[*]}"))")
  if [ ${#regen[@]} -gt 0 ]; then
    echo "strip $name: ${regen[*]}"
    for path in "${regen[@]}"; do run rm -rf "${wt:?}/$path"; done
  fi
done

if [ ${#mains[@]} -gt 0 ]; then
  for main in $(printf '%s\n' "${mains[@]}" | sort -u); do
    run git -C "$main" worktree prune
  done
fi

echo "$removed worktrees removed, ${#kept[@]} stale ones kept:"
for k in "${kept[@]}"; do echo "  $k"; done
