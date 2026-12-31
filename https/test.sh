#!/bin/sh
# Checks, tests and lints `cardio.https` against the Cardio beside it. Its package.blood names a released
# Cardio, because that is what projects fetch, so this builds a workspace in which both are members.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/cardio" "$work/https"
cp -R "$here/package.blood" "$here/src" "$work/cardio"
cp "$here"/https/*.blood "$work/https"
sed 's/\(name: "cardio"\), source: [^}]*}/\1/' "$here/https/package.blood" >"$work/https/package.blood"
if grep -q 'source: .Git' "$work/https/package.blood"; then echo "test.sh: package.blood still names a released Cardio" >&2; exit 1; fi
version=$(sed -nE 's/^ *toolchain: "([0-9.]+)".*/\1/p' "$here/workspace.blood")
cat >"$work/workspace.blood" <<END
Workspace {
    members: ["cardio", "https"]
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
