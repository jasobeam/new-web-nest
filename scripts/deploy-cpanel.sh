#!/bin/bash
set -euo pipefail
umask 077
APP=/home/garciatropical/apps/garcias
REPO=/home/garciatropical/repositories/new-web-nest
VENV=/home/garciatropical/nodevenv/apps/garcias/24
test -f "$APP/app.cjs"
test -f "$APP/.output/server/index.mjs"
test -f "$VENV/bin/activate"
mkdir -p "$APP/tmp"
exec > >(tee -a "$APP/tmp/deploy.log") 2>&1
echo "Deployment started: $(date -Is)"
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
git -C "$REPO" archive HEAD | tar -xf - -C "$WORK"
cd "$WORK"
npm install --include=dev --no-audit --no-fund
npm audit --audit-level=high
npx --no-install tsc --noEmit
npm run test
NITRO_PRESET=node-server npm run build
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
