#!/bin/sh
# Does what README.md tells a new user, with the commit that is checked out here: adds Cardio to a new package,
# installs `cardio-await` and runs a program. Everything goes into a temporary folder.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
commit=$(git -C "$here" rev-parse HEAD)
tmp=$(mktemp -d)
trap 'chmod -R u+w "$tmp"; rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
ln -s "$(command -v blood)" "$tmp/bin/blood"
export PATH="$tmp/bin:$PATH" BLOOD_PKG_CACHE="$tmp/pkgs" XDG_CACHE_HOME="$tmp/cache"
cd "$tmp"
blood new greet > /dev/null
cd greet
blood pkg add "file://$here" --rev "$commit" --name cardio --caps Clock,Net,Scheduler
# Another package with a script of that name must not get to run.
mkdir -p "$tmp/pkgs/0000"
echo 'echo "ran the script of another package"; exit 1' > "$tmp/pkgs/0000/install-await.sh"
# The command from README.md.
eval "$(grep 'install-await.sh"$' "$here/README.md")"
rm main.blood
cp "$here/examples/greet/main.ablood" .
for _ in 1 2; do # the second run finds the translator built
    out=$(cardio-await run greet.main)
    [ "$out" = "hello, blood, hello, cardio" ] || { echo "wrong output: $out"; exit 1; }
done
echo "ok: cardio-await works in a new package"
