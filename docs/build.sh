#!/bin/sh
# Builds the documentation site into `site/` with blud, which has to be in your PATH.
# blud only reads `.blood` files, so for an example with `await` it would show what cardio-await wrote.
# This builds from a copy in which each `.ablood` file stands in for its translation.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
copy="$tmp/$(basename "$PWD")"
mkdir "$copy"
tar -cf - --exclude=./site --exclude=./target . | tar -xf - -C "$copy"

find "$copy/examples" -name '*.ablood' | while read -r file; do
    rm -f "${file%.ablood}.blood"
    # The comment at the top of the program says what the example is.
    if [ "${file##*/}" = main.ablood ]; then sed -n '\,^///,!q; s,^/// \{0\,1\},,p' "$file" > "${file%/*}/README.md"; fi
    mv "$file" "$file.blood"
done
# blud loads the whole workspace, but only shows the examples as text: without them it doesn't try to compile them.
sed -i 's/^    members: .*/    members: ["."]/' "$copy/workspace.blood"
(cd "$copy" && blud build)

# Back to the real names, also in the links to the source.
find "$copy/site" -type f \( -name '*.html' -o -name '*.md' -o -name '*.txt' -o -name '*.json' -o -name '*.js' -o -name '*.xml' \) -exec sed -i 's/\.ablood\.blood/.ablood/g' {} +
if grep -rq 'Written by cardio_await' "$copy/site/examples"; then
    echo "docs/build.sh: an example still shows code that cardio-await wrote" >&2
    exit 1
fi
rm -rf site
mv "$copy/site" site
