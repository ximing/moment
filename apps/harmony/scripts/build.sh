#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
IDE="${DEVECO_HOME:-/Applications/DevEco-Studio.app/Contents}"
export DEVECO_SDK_HOME="${DEVECO_SDK_HOME:-$IDE/sdk}"
export JAVA_HOME="$IDE/jbr/Contents/Home"
export PATH="$IDE/tools/node/bin:$IDE/tools/ohpm/bin:$JAVA_HOME/bin:$PATH"
"$IDE/tools/hvigor/bin/hvigorw" --mode module -p product=default -p module=entry@default \
  -p buildMode="${BUILD_MODE:-debug}" assembleHap --no-daemon "$@"

# Hvigor reuses one output path for both modes. Keep separate local artifacts.
HAP=entry/build/default/outputs/default/entry-default-unsigned.hap
if [[ -f "$HAP" ]]; then
  mkdir -p build/artifacts
  cp "$HAP" "build/artifacts/moment-${BUILD_MODE:-debug}-unsigned.hap"
fi
