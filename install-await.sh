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
case ":$PATH:" in *":$to:"*) ;; *) echo "add $to to your PATH to use it" ;; esac
