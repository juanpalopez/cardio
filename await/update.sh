#!/bin/sh
# Translates every .ablood file in this repository again. Builds the translator from a copy, because
# `blood` loads the whole workspace, which may not compile while its translated files are old.
set -eu
cd "$(dirname "$0")/.."
tool=$(mktemp -d)
trap 'rm -rf "$tool"' EXIT
cp -r await/src await/package.blood "$tool"
(cd "$tool" && blood build --release cardio_await.main -o "$tool/cardio-await")
"$tool/cardio-await"
