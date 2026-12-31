#!/bin/sh
# Does what README.md tells a new user, with the commit that is checked out here: adds Cardio to a new package
# and runs a program with `async.blood`, then with the command `cardio-await`. Everything goes into a temporary folder.
# With a version, `install_test.sh 0.0.26`, the package pins that Blood, which can be newer than the one that is running.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
commit=$(git -C "$here" rev-parse HEAD)
tmp=$(mktemp -d)
trap 'chmod -R u+w "$tmp"; rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
# Notes which version each call uses.
real=$(command -v blood)
printf '#!/bin/sh\n[ "$1" = -V ] || "%s" -V >> "%s"\nexec "%s" "$@"\n' "$real" "$tmp/versions" "$real" > "$tmp/bin/blood"
chmod +x "$tmp/bin/blood"
export PATH="$tmp/bin:$PATH" BLOOD_PKG_CACHE="$tmp/pkgs" XDG_CACHE_HOME="$tmp/cache"
cd "$tmp"
blood new greet > /dev/null
cd greet
if [ $# -gt 0 ]; then
    sed "s/^Package {/&\n    toolchain: \"$1\"/" package.blood > "$tmp/pinned"
    cat "$tmp/pinned" > package.blood
fi
: > "$tmp/versions"
blood pkg add "file://$here" --rev "$commit" --name cardio --caps Clock,Net,Scheduler
rm main.blood
cp "$here/examples/greet/main.ablood" .
# The command from README.md.
eval "$(grep '/async.blood" > async.blood$' "$here/README.md")"
greets() {
    out=$("$@" 2> "$tmp/errors") || { cat "$tmp/errors"; echo "failed: $*"; exit 1; }
    [ "$out" = "hello, blood, hello, cardio" ] || { echo "wrong output: $out"; exit 1; }
}
greets blood run async.blood -- run greet.main
blood check
blood lint
blood run async.blood -- --check
sed 's/millis(50)/millis(51)/' "$here/examples/greet/main.ablood" > main.ablood
if blood run async.blood -- --check 2> /dev/null; then echo "--check passed an old translation"; exit 1; fi
rm main.blood
# In CI nothing is fetched. A package that lists `caps` keeps `async.blood` out, as docs/start.md says.
sed 's/^Package {/&\n    caps: [.Clock, .Net, .Scheduler, .Stdio]\n    unloaded: ["async.blood"]/' package.blood > "$tmp/limited"
cat "$tmp/limited" > package.blood
(export BLOOD_PKG_CACHE="$tmp/ci/pkgs"; greets blood run async.blood -- run greet.main)
blood check
# Nothing is fetched yet on a second computer.
export BLOOD_PKG_CACHE="$tmp/other/pkgs"
# Another package with a script of that name must not get to run.
mkdir -p "$BLOOD_PKG_CACHE/0000"
echo 'echo "ran the script of another package"; exit 1' > "$BLOOD_PKG_CACHE/0000/install-await.sh"
# The command from docs/await.md.
install=$(grep 'install-await.sh"$' "$here/docs/await.md")
eval "$install"
said=$(PATH="$tmp/bin/:$PATH"; eval "$install")
case "$said" in *warning*|*"to your PATH"*) echo "wrong advice: $said"; exit 1 ;; esac
rm main.blood
for _ in 1 2; do # the second run finds the translator built
    greets cardio-await run greet.main
done
[ "$(sort -u "$tmp/versions" | wc -l)" -eq 1 ] || { echo "used more than one Blood:"; sort -u "$tmp/versions"; exit 1; }
echo "ok: async.blood and cardio-await work in a new package"
