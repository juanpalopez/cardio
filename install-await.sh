#!/bin/sh
# Puts the command `cardio-await` beside `blood`, or in ~/.local/bin. Once for each computer:
# it then uses the version of Cardio that each project has.
set -eu
from=$(cd "$(dirname "$0")" && pwd)/cardio-await
to=$(dirname "$(command -v blood || echo /none/blood)")
[ -w "$to" ] || { to="$HOME/.local/bin"; mkdir -p "$to"; }
new=$(mktemp "$to/cardio-await.XXXXXX")
cat "$from" > "$new"
chmod 755 "$new"
mv "$new" "$to/cardio-await"
echo "installed $to/cardio-await"
first=$(command -v cardio-await || true)
if [ -n "$first" ] && [ "$first" != "$to/cardio-await" ]; then echo "warning: $first comes first in your PATH and still runs instead: delete it"; fi
case ":$PATH:" in *":$to:"*) ;; *) echo "add $to to your PATH to use it" ;; esac
