#!/usr/bin/env bash
# Builds aprism's images from a checkout and pushes them to a registry the
# cluster pulls from. Mirrors aprism-ops/onprem/build-bundle.yml.
#
#   REGISTRY=registry.example.com/aprism \
#   BACKEND_BASE_URL=https://api.aprism.example.com \
#   ./build-images.sh [component ...]
#
# Components: api agent-server extension-server radar inference-api postgresql
# console (default: all). The Triton nl-identifier image is built from
# aios-aprism-nl-identifier; see README.md.
#
# Environment:
#   REGISTRY          required; images are pushed as $REGISTRY/<name>:$TAG
#   APRISM_DIR        aprism checkout (default: ../aprism)
#   TAG               default: the checkout's 12-char commit, -dirty if modified
#   PLATFORM          default: linux/amd64
#   BACKEND_BASE_URL  required for console; the api-server's public URL
#   CONSOLE_ENVIRONMENT  console ENVIRONMENT (default: production)
#   SENTRY_DSN        optional, console only
#   DOCKER            docker or podman (default: docker)
#   PUSH              set to 0 to build without pushing
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
APRISM_DIR="$(cd "${APRISM_DIR:-$here/../aprism}" && pwd)"
PLATFORM="${PLATFORM:-linux/amd64}"
DOCKER="${DOCKER:-docker}"
PUSH="${PUSH:-1}"
: "${REGISTRY:?set REGISTRY, e.g. registry.example.com/aprism}"

if [ -z "${TAG:-}" ]; then
  TAG="$(git -C "$APRISM_DIR" rev-parse --short=12 HEAD)"
  git -C "$APRISM_DIR" diff-index --quiet HEAD -- || TAG="$TAG-dirty"
fi

components=("$@")
if [ ${#components[@]} -eq 0 ]; then
  components=(api agent-server extension-server radar inference-api postgresql console)
fi

build() {
  local name="$1"; shift
  local image="$REGISTRY/$name:$TAG"
  echo "==> $image"
  "$DOCKER" build --platform "$PLATFORM" --tag "$image" "$@"
  if [ "$PUSH" != 0 ]; then
    "$DOCKER" push "$image"
  fi
}

for c in "${components[@]}"; do
  case "$c" in
    api)
      build aprism-api \
        --build-arg GIT_BUILD="$TAG" \
        --build-context agent-server="$APRISM_DIR/agent-server" \
        --build-context rules="$APRISM_DIR/rules" \
        -f "$APRISM_DIR/api-server/Containerfile" "$APRISM_DIR/api-server"
      ;;
    agent-server)
      build aprism-agent-server \
        -f "$APRISM_DIR/agent-server/Containerfile" "$APRISM_DIR/agent-server"
      ;;
    extension-server)
      build aprism-extension-server \
        -f "$APRISM_DIR/agent-server/extensionserver/deploy/Containerfile" "$APRISM_DIR/agent-server"
      ;;
    radar)
      build aprism-radar \
        -f "$APRISM_DIR/agent-server/radar/deploy/Containerfile" "$APRISM_DIR/agent-server"
      ;;
    inference-api)
      # Triton client, not SageMaker. One worker per pod (WEB_CONCURRENCY).
      build aprism-inference-api \
        --build-arg sagemaker=false \
        --build-arg worker_processes=1 \
        -f "$APRISM_DIR/inference-service/Dockerfile" "$APRISM_DIR/inference-service"
      ;;
    postgresql)
      build aprism-postgresql \
        -f "$APRISM_DIR/infra/sandbox/postgres/Containerfile" "$APRISM_DIR/infra/sandbox/postgres"
      ;;
    console)
      : "${BACKEND_BASE_URL:?set BACKEND_BASE_URL, e.g. https://api.aprism.example.com}"
      build aprism-console \
        --build-arg BACKEND_BASE_URL="$BACKEND_BASE_URL" \
        --build-arg ENVIRONMENT="${CONSOLE_ENVIRONMENT:-production}" \
        --build-arg SENTRY_DSN="${SENTRY_DSN:-}" \
        --build-context console="$here/images/console" \
        -f "$here/images/console/Containerfile" "$APRISM_DIR"
      ;;
    *)
      echo "unknown component: $c" >&2
      exit 1
      ;;
  esac
done

echo
echo "Built $TAG. In the site's values:"
echo "  image:"
echo "    registry: $REGISTRY"
echo "    tag: $TAG"
