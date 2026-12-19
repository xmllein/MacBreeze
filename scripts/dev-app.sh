#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
MODE="both"
CONFIG="debug"
SKIP_BUILD=0

usage() {
  cat <<'EOF'
Usage: ./scripts/dev-app.sh [options]

Options:
  --both        Run MenuBarAgent + MainApp together (default)
  --app         Run MainApp only
  --agent       Run MenuBarAgent only
  --release     Build and run release binaries (default: debug)
  --no-build    Skip `swift build` before launching
  -h, --help    Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --both|both)       MODE="both"; shift ;;
    --app|app)         MODE="app"; shift ;;
    --agent|agent)     MODE="agent"; shift ;;
    --release|release) CONFIG="release"; shift ;;
    --no-build)        SKIP_BUILD=1; shift ;;
    -h|--help)         usage; exit 0 ;;
    *)
      echo "Unknown option: $1" >&2
      usage
      exit 1
      ;;
  esac
done

cd "$ROOT_DIR"

if [[ "$SKIP_BUILD" -eq 0 ]]; then
  echo "==> Building ($CONFIG)..."
  if [[ "$CONFIG" == "release" ]]; then
    swift build -c release
  else
    swift build
  fi
fi

BIN_DIR="$ROOT_DIR/.build/$CONFIG"
MAIN_BIN="$BIN_DIR/MainApp"
AGENT_BIN="$BIN_DIR/MenuBarAgent"

# Interface strings: a binary run outside an .app looks for <language>.lproj next to itself,
# so copy them out of the DesignKit resource bundle (scripts/build_app.sh does the same for the .app).
shopt -s nullglob
for dir in "$BIN_DIR"/MacBreeze_DesignKit.bundle/*.lproj "$BIN_DIR"/MacBreeze_DesignKit.bundle/Contents/Resources/*.lproj; do
  rm -rf "$BIN_DIR/$(basename "$dir")"
  cp -R "$dir" "$BIN_DIR/"
done
shopt -u nullglob

# Stop any previously running dev instances from this workspace
pkill -f "$BIN_DIR/MainApp" 2>/dev/null || true
pkill -f "$BIN_DIR/MenuBarAgent" 2>/dev/null || true

AGENT_PID=""
cleanup() {
  if [[ -n "$AGENT_PID" ]] && kill -0 "$AGENT_PID" 2>/dev/null; then
    kill "$AGENT_PID" 2>/dev/null || true
  fi
}
trap cleanup EXIT INT TERM

case "$MODE" in
  agent)
    echo "==> Launching MenuBarAgent ($CONFIG)..."
    exec "$AGENT_BIN"
    ;;
  app)
    echo "==> Launching MainApp ($CONFIG)..."
    exec "$MAIN_BIN"
    ;;
  both)
    echo "==> Launching MenuBarAgent in background ($CONFIG)..."
    "$AGENT_BIN" >/tmp/macbreeze-agent.log 2>&1 &
    AGENT_PID=$!
    sleep 0.3
    echo "==> Launching MainApp ($CONFIG)... (Press Ctrl+C or close window to stop)"
    "$MAIN_BIN"
    ;;
esac
