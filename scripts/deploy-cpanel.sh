#!/bin/bash
set -euo pipefail
umask 077
APP=/home/garciatropical/apps/garcias
REPO=/home/garciatropical/repositories/new-web-nest
VENV=/home/garciatropical/nodevenv/apps/garcias/24
mkdir -p "$APP/tmp"
exec >> "$APP/tmp/deploy.log" 2>&1
echo "Deployment started: $(date -Is)"
trap 'echo "ERROR: line $LINENO, exit $?"' ERR
set -E
echo "Checking application and Node environment"
test -f "$APP/app.cjs"
test -f "$APP/.output/server/index.mjs"
test -f "$VENV/bin/activate"
# CloudLinux activation scripts may access unset variables.
set +u
source "$VENV/bin/activate"
set -u
node --version
npm --version
node -e 'if (process.versions.node.split(".")[0] !== "24") process.exit(1)'
WORK=$(mktemp -d "$APP/.deploy-build.XXXXXX")
STAGED=""
BACKUP=""
cleanup() {
  status=$?
  trap - EXIT
  if [ "$status" -ne 0 ] && [ -n "$BACKUP" ] && [ ! -e "$APP/.output" ] && [ -d "$BACKUP" ]; then
    mv "$BACKUP" "$APP/.output"
  fi
  if [ -n "$STAGED" ] && [ -d "$STAGED" ]; then rm -rf "$STAGED"; fi
  rm -rf "$WORK"
  exit "$status"
}
trap cleanup EXIT
# Build from the committed snapshot outside the live application and Git checkout.
echo "Preparing build snapshot"
git -C "$REPO" archive HEAD | tar -xf - -C "$WORK"
cd "$WORK"
test -f "$WORK/package.json"
# CloudLinux may export a prefix pointing to the application's virtualenv.
unset npm_config_prefix NPM_CONFIG_PREFIX npm_config_local_prefix NPM_CONFIG_LOCAL_PREFIX
unset npm_config_global NPM_CONFIG_GLOBAL
export RAYON_NUM_THREADS=1
export UV_THREADPOOL_SIZE=1
export GOMAXPROCS=1
export TOKIO_WORKER_THREADS=1
export NODE_OPTIONS="${NODE_OPTIONS:+$NODE_OPTIONS }--v8-pool-size=1"
echo "Build directory: $WORK"
echo "Worker pools limited to one thread"
echo "Installing dependencies"
npm --prefix "$WORK" --global=false install --include=dev --no-audit --no-fund
npm --prefix "$WORK" --global=false audit --audit-level=high
node "$WORK/node_modules/typescript/bin/tsc" --noEmit
echo "Running tests with one worker"
npm --prefix "$WORK" --global=false run test -- --maxWorkers=1 --no-file-parallelism
echo "Compiling Node server"
NITRO_PRESET=node-server npm --prefix "$WORK" --global=false run build
test -s .output/server/index.mjs
test -d .output/public/assets
node -e 'const p=require("./.output/nitro.json").preset; if (!["node-server","node_server","node"].includes(p)) throw new Error("Unexpected Nitro preset: "+p)'
node --check .output/server/index.mjs
# Keep the application entry point and environment settings unchanged.
STAGED=$(mktemp -d "$APP/.output-next.XXXXXX")
cp -a .output/. "$STAGED/"
test -s "$STAGED/server/index.mjs"
BACKUP="$APP/.output_backup_$(date +%Y%m%d_%H%M%S)_$$"
mv "$APP/.output" "$BACKUP"
mv "$STAGED" "$APP/.output"
STAGED=""
touch "$APP/tmp/restart.txt"
echo "Deployment complete: $(date -Is)"
echo "Previous output retained at $BACKUP"
