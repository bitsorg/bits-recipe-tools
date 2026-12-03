#!/bin/bash
# lint-out-of-source.sh — guard the out-of-source / read-only-SOURCES invariant.
#
# Every bits recipe must build from its private rsync'd copy and treat the shared
# SOURCES tree as read-only. This catches the two ways a recipe breaks that:
#
#   1. Pointing cmake at "$SOURCEDIR" instead of the framework indirection
#      (-S "$BITS_CMAKE_SRC" -B "$BITS_CMAKE_BUILD"). Such a recipe configures
#      from SOURCES, so any in-tree write (Davix bundled-curl, codegen) lands on
#      the shared tree.
#   2. Writing into "$SOURCEDIR" directly (an in-place editor -- sed/perl/ruby
#      -i or --in-place -- tar -C / redirect / copy whose destination is under
#      SOURCEDIR). Reads (cp FROM SOURCEDIR into INSTALLROOT, rsync FROM
#      SOURCEDIR) are fine and are not flagged.
#
# Backslash continuations are joined before the checks, which are line-based
# greps: bdsim hid a `sed -i` from this lint by putting the SOURCEDIR path on the
# next line, and the build only failed once SOURCES was mounted read-only.
#
# Known gaps, so nobody trusts this further than it goes: a write whose target
# comes from a variable, `patch -d`, an editor driven through `python -c`, and
# `sed` fed as `;`-separated tokens. This catches the shapes recipes use, not
# every shape possible.
#
# Usage: lint-out-of-source.sh [recipe-dir ...]   (default: current directory)
# Exit non-zero if any violation is found. Wire into CI.

set -u
dirs=("${@:-.}")
rc=0

# Scan only the recipe body (after the first '---'); the YAML header isn't shell.
body() { awk 'p{print} /^---[[:space:]]*$/{p=1}' "$1"; }

# Join backslash continuations onto one logical line, so a command and a
# SOURCEDIR argument written below it are visible to the line-based greps.
# awk, not sed: a sed loop over a body whose LAST line ends in a backslash
# either spins forever or (POSIX `N` at end of input) drops the line.
join_continuations() {
  awk '{ line = $0
         while (line ~ /\\$/) {
           sub(/\\$/, "", line)
           if ((getline nxt) <= 0) break
           sub(/^[[:space:]]+/, "", nxt)
           line = line " " nxt
         }
         print line }'
}

while IFS= read -r -d '' f; do
  b="$(body "$f")"
  # Drop FULL-LINE comments only (a comment may legitimately mention these), then
  # join continuations. A trailing `#` is left alone deliberately: 25 recipes here
  # use the `` `# note` \ `` idiom inside a continued command, and stripping from
  # the `#` would take the continuation backslash with it -- which is how bdsim's
  # write stayed invisible to this lint.
  code="$(printf '%s\n' "$b" | sed -E 's/^[[:space:]]*#.*$//' | join_continuations)"

  # 1. cmake pointed at $SOURCEDIR
  if printf '%s\n' "$code" | grep -qE 'cmake[[:space:]]+("?\$\{?SOURCEDIR|.*-S[[:space:]]+"?\$\{?SOURCEDIR)'; then
    echo "ERROR  $f: cmake reads \$SOURCEDIR — use -S \"\$BITS_CMAKE_SRC\" -B \"\$BITS_CMAKE_BUILD\""
    rc=1
  fi

  # 2. in-place writes into $SOURCEDIR
  # An in-place editor whose target is $SOURCEDIR. [^|;&]* so a match cannot run
  # across a pipe or a `&&`/`;` into a later, unrelated mention of SOURCEDIR, and
  # the leading (^|[[:space:]]) so "parsed -i ..." is not read as "sed -i ...".
  if printf '%s\n' "$code" | grep -qE '(^|[[:space:]])(sed|perl|ruby)[[:space:]]+([^-|;&[:space:]][^|;&[:space:]]*[[:space:]]+)*(-[a-zA-Z]*i|--in-place)[^|;&]*\$\{?SOURCEDIR'; then
    echo "ERROR  $f: an in-place edit touches \$SOURCEDIR — edit the rsync'd copy instead"
    rc=1
  fi
  if printf '%s\n' "$code" | grep -qE '(tar[^|]*-C[[:space:]]+"?\$\{?SOURCEDIR|>[[:space:]]*"?\$\{?SOURCEDIR|-DDESTINATION=[^[:space:]]*\$\{?SOURCEDIR)'; then
    echo "ERROR  $f: writes output under \$SOURCEDIR — write under the copy (\$PWD / \$BITS_CMAKE_SRC)"
    rc=1
  fi
  # copy/move whose DESTINATION (last token) is under $SOURCEDIR
  if printf '%s\n' "$code" | grep -qE '\b(cp|mv|rsync)\b[^|]*[[:space:]]"?\$\{?SOURCEDIR[^"[:space:]]*"?[[:space:]]*(&&|\||;|$)'; then
    echo "ERROR  $f: copies INTO \$SOURCEDIR — destination must be the copy or INSTALLROOT"
    rc=1
  fi
done < <(find "${dirs[@]}" -name '*.sh' -type f -print0 2>/dev/null)

if [ "$rc" -eq 0 ]; then
  echo "lint-out-of-source: OK — no recipe builds from or writes to SOURCES"
fi
exit "$rc"
