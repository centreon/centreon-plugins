#!/usr/bin/env bash
# Lists the historic forms of doc/perl/guide/review-idioms.md in the lines a
# change adds to src/*.pm: committed since the branch left its base,
# uncommitted and untracked. Each hit is fixed, or justified in the PR.
#
#   resources/tools/review-idioms.sh [--base <ref>]
#
#   --base   branch to compare with (default: origin/develop)
#
# Exit code: 0 no hit, 1 hits (listed), 2 usage or git error.
set -uo pipefail

base='origin/develop'
while (($# > 0)); do
  case $1 in
    --base)
      (($# >= 2)) || { echo 'ERROR --base needs a value.' >&2; exit 2; }
      base="$2"
      shift 2
      ;;
    --base=*)
      base="${1#--base=}"
      shift
      ;;
    -h | --help)
      sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      echo "ERROR unknown option: $1 (see --help)." >&2
      exit 2
      ;;
  esac
done

root="$(git rev-parse --show-toplevel 2> /dev/null)" || { echo 'ERROR not in a git repository.' >&2; exit 2; }
cd "${root}" || exit 2
merge_base="$(git merge-base HEAD "${base}" 2> /dev/null)" ||
  { echo "ERROR unknown base ${base}: git fetch origin, or pass --base." >&2; exit 2; }

# One rule per line: regex on an added line, historic form, expected form.
rules="$(cat << 'RULES'
add_option_msg\(short_msg	add_option_msg(short_msg => ...) then option_exit()	option_exit(short_msg => ...) in one call; two calls only for a long_msg
defined[ (].*(&&|and) .*(ne|eq) ''	defined($x) && $x ne '' and the like	is_not_empty($x), is_empty($x)
sprintf\('[^%']*'\)	sprintf('fixed text')	the string alone
Need to specify	'Need to specify --x option.' tested in check_options	not_empty => 1 in add_options, except for a secret a password manager can provide
sub set_(options|defaults)	set_options or set_defaults in a custom mode	none of them in a new custom mode
RULES
)"

# Added lines as "<file>:<line>\t<text>", from the diff and the untracked files.
added() {
  git diff -U0 --no-renames "${merge_base}" -- 'src/*.pm' |
    awk '/^diff --git /{ header = 1; next }
         header && /^\+\+\+ /{ file = substr($0, 7); header = 0; next }
         /^@@/{ match($0, /\+[0-9]+/); line = substr($0, RSTART + 1, RLENGTH - 1) + 0; next }
         !header && /^\+/{ print file ":" line "\t" substr($0, 2); line++ }'
  git ls-files --others --exclude-standard -- 'src/*.pm' |
    while IFS= read -r file; do
      awk -v file="${file}" '{ print file ":" NR "\t" $0 }' "${file}"
    done
}

added | awk -F '\t' '
  NR == FNR { regex[++n] = $1; historic[n] = $2; expected[n] = $3; next }
  {
    where = $1; text = substr($0, length(where) + 2)
    for (i = 1; i <= n; i++) {
      if (text ~ regex[i]) {
        trimmed = text; sub(/^[[:space:]]+/, "", trimmed)
        printf "ERROR %s: %s\n  WHY  historic form: %s\n  FIX  %s (doc/perl/guide/review-idioms.md)\n", where, trimmed, historic[i], expected[i]
        hits++
      }
    }
  }
  END { exit hits > 0 ? 1 : 0 }
' <(printf '%s\n' "${rules}") -
