#!/usr/bin/env bash
# Build the distribution archive once, then publish its exact embedded entry HAP.
set -euo pipefail
cd "$(dirname "$0")/.."
output="$PWD/build/release"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/harmony/entry" "$tmp/harmony/scripts"
cp -R AppScope hvigor build-profile.json5 hvigorfile.ts oh-package.json5 "$tmp/harmony/"
cp -R entry/{src,build-profile.json5,hvigorfile.ts,oh-package.json5} "$tmp/harmony/entry/"
cp scripts/check-hap.mjs "$tmp/harmony/scripts/"
cd "$tmp/harmony"

# Only change the disposable copy, including when reproducing a tagged build locally.
version=$(node --input-type=module - "${1:-}" <<'NODE'
import { readFileSync, writeFileSync } from 'node:fs'
const path = 'AppScope/app.json5'
const config = JSON.parse(readFileSync(path, 'utf8'))
const app = config.app
const tag = process.argv[2]
const match = /^v?(0|[1-9]\d*)\.(0|[1-9]\d?)\.(0|[1-9]\d?)$/.exec(tag || app.versionName)
if (!match) throw new Error('Expected vMAJOR.MINOR.PATCH with minor and patch in 0..99')
const [, major, minor, patch] = match
const code = Number(major) * 10000 + Number(minor) * 100 + Number(patch)
if (code < 1 || code > 2147483647) throw new Error('Version code out of range')
if (tag) {
  app.versionName = [major, minor, patch].join('.')
  app.versionCode = code
  writeFileSync(path, JSON.stringify(config))
}
console.log(app.versionName)
NODE
)

export BUILD_MODE=release
if [[ -n "${HARMONY_CLI_HOME:-}" ]]; then
  export DEVECO_SDK_HOME="$HARMONY_CLI_HOME/sdk"
  export PATH="$HARMONY_CLI_HOME/bin:$HARMONY_CLI_HOME/tool/node/bin:$PATH"
  hvigor="$HARMONY_CLI_HOME/bin/hvigorw"
else
  ide="${DEVECO_HOME:-/Applications/DevEco-Studio.app/Contents}"
  export DEVECO_SDK_HOME="$ide/sdk"
  export JAVA_HOME="$ide/jbr/Contents/Home"
  export PATH="$ide/tools/node/bin:$ide/tools/ohpm/bin:$JAVA_HOME/bin:$PATH"
  hvigor="$ide/tools/hvigor/bin/hvigorw"
fi
"$hvigor" --mode project -p product=default -p buildMode=release assembleApp --no-daemon

base="moment-harmony-$version-unsigned"
app="build/outputs/default/harmony-default-unsigned.app"
# GitHub and web proxies sometimes reject .app downloads. Preserve the APP in a ZIP.
cp "$app" "$base.app"
unzip -p "$app" entry-default.hap > "$base.hap"
node scripts/check-hap.mjs "$base.hap"
zip -q "$base.app.zip" "$base.app"
shasum -a 256 "$base.hap" "$base.app.zip" > "$base.sha256"
mkdir -p "$output"
cp "$base.hap" "$base.app.zip" "$base.sha256" "$output/"
printf 'Artifacts: %s/%s.*\n' "$output" "$base"
if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  echo "version=$version" >> "$GITHUB_OUTPUT"
fi
