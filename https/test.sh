#!/bin/sh
# Checks, tests and lints `cardio.https` and its example against the Cardio beside it. Its package.blood names a released
# Cardio, because that is what projects fetch, so this builds a workspace of them all.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/cardio" "$work/https" "$work/example"
cp -R "$here/package.blood" "$here/src" "$work/cardio"
cp "$here"/https/*.blood "$work/https"
cp "$here"/https/example/*.blood "$work/example"
# The example's grants go to the workspace, below.
for of in https example; do
    from="$here/https/package.blood"
    if [ "$of" = example ]; then from="$here/https/example/package.blood"; fi
    sed -e 's/\(name: "cardio[.a-z]*"\), source: [^}]*}/\1/' -e '/^    grants: \[/,/^    \]/d' "$from" >"$work/$of/package.blood"
    if grep -q 'source: .Git' "$work/$of/package.blood"; then echo "test.sh: $from still names a released Cardio" >&2; exit 1; fi
done
version=$(sed -nE 's/^ *toolchain: "([0-9.]+)".*/\1/p' "$here/workspace.blood")
cat >"$work/workspace.blood" <<END
Workspace {
    members: ["cardio", "https", "example"]
    toolchain: "$version"
    grants: [
        Grant { source: .Blood, via: ["http", "schedule"], caps: [.Clock] }
        Grant { source: .Blood, via: ["http", "tls.io"], caps: [.Fs, .Net] }
    ]
}
END
cd "$work"
blood pkg lock
blood check
blood test --timeout 20 cardio.https
blood lint
