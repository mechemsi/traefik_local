#!/usr/bin/env bash
# reset-staging.sh — wipe and rebuild every staging stack from current code,
# in dependency order, so a branch switch or a seed-data change never has to
# fight stale persistent state. Each project's own `make reset-staging` does
# the actual work (own compose project, own volumes — see that Makefile
# target for why); this just calls them in the order that matters and adds
# voicebridge's two instances, which don't have a Makefile of their own.
#
# Order matters: system_backend_staging reads admin_platform_staging's
# database directly (DB_SECONDARY_URL, not an API) — reset admin_platform
# FIRST or system_backend comes up pointed at a database with nothing in it
# yet (not an error, just empty reads until admin_platform is seeded).
#
# Usage: ./reset-staging.sh [admin_platform|system_backend|voicebridge|all]
#   (default: all)
#
# Assumes sibling checkouts under the same parent directory as this hub
# (~/projects/admin_platform, ~/projects/system_backend, ~/projects/
# voicebridge) — override any of them if that's not your layout:
#   ADMIN_PLATFORM_DIR=/path/to/admin_platform ./reset-staging.sh
set -euo pipefail

HUB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECTS_DIR="$(dirname "$HUB_DIR")"

ADMIN_PLATFORM_DIR="${ADMIN_PLATFORM_DIR:-$PROJECTS_DIR/admin_platform}"
SYSTEM_BACKEND_DIR="${SYSTEM_BACKEND_DIR:-$PROJECTS_DIR/system_backend}"
VOICEBRIDGE_DIR="${VOICEBRIDGE_DIR:-$PROJECTS_DIR/voicebridge}"

TARGET="${1:-all}"

reset_admin_platform() {
  echo "=== admin_platform: reset-staging ==="
  make -C "$ADMIN_PLATFORM_DIR" reset-staging
}

reset_system_backend() {
  echo "=== system_backend: reset-staging ==="
  make -C "$SYSTEM_BACKEND_DIR" reset-staging
}

# No Makefile in voicebridge (see docker-compose-staging.yml's own header) —
# each instance is its own compose project, so reset each explicitly. Redis
# is the only state here (outbound-slot counters, waiting queue) — there's
# no schema/seed to worry about, just don't let stale queue state survive a
# reset.
reset_voicebridge_instance() {
  local project="$1" pod_id="$2" host_port="$3" host="$4"
  echo "=== voicebridge ($pod_id): reset-staging ==="
  (
    cd "$VOICEBRIDGE_DIR"
    export COMPOSE_PROJECT_NAME="$project" POD_ID="$pod_id" HOST_PORT="$host_port" VOICEBRIDGE_HOST="$host"
    docker compose -f docker-compose-staging.yml --env-file .env.staging down -v
    docker compose -f docker-compose-staging.yml --env-file .env.staging up -d --build
  )
}

reset_voicebridge() {
  reset_voicebridge_instance voicebridge_staging_1 voicebridge-staging-1 3101 voicebridge-staging-1.localhost
  reset_voicebridge_instance voicebridge_staging_2 voicebridge-staging-2 3102 voicebridge-staging-2.localhost
}

case "$TARGET" in
  admin_platform) reset_admin_platform ;;
  system_backend) reset_system_backend ;;
  voicebridge)    reset_voicebridge ;;
  all)
    reset_admin_platform
    reset_system_backend
    reset_voicebridge
    echo ""
    echo "All staging stacks rebuilt from current code. admin_platform has a fresh"
    echo "superadmin (staging@blizy.tech unless overridden) but demo data needs an"
    echo "account_id — see admin_platform's own \`make reset-staging\` output above."
    ;;
  *)
    echo "Usage: $0 [admin_platform|system_backend|voicebridge|all]" >&2
    exit 1
    ;;
esac
