#!/usr/bin/env bash
set -euo pipefail

# Packages the Flutter Web client as a pure static subfolder bundle
# (defaulting to /dojo/ -> dist/dojo/) with zero server-side PHP files,
# ready to upload into public_html/dojo/ alongside an existing public root website.
#
# Usage:
#   SUPABASE_URL="https://<project>.supabase.co" \
#   SUPABASE_ANON_KEY="<publishable-or-anon-key>" \
#   ./scripts/build_web_bundle.sh [/dojo/] [out_dir]

BASE_HREF="${1:-/dojo/}"
if [[ "${BASE_HREF}" != /* ]]; then
  BASE_HREF="/${BASE_HREF}"
fi
if [[ "${BASE_HREF}" != */ ]]; then
  BASE_HREF="${BASE_HREF}/"
fi

SLUG="${BASE_HREF#/}"
SLUG="${SLUG%/}"
if [[ -z "${SLUG}" ]]; then
  SLUG="root"
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
OUT_DIR="${2:-${REPO_ROOT}/dist/${SLUG}}"

FLUTTER_BIN="${FLUTTER_BIN:-}"
if [[ -z "${FLUTTER_BIN}" ]]; then
  if command -v flutter >/dev/null 2>&1; then
    FLUTTER_BIN="$(command -v flutter)"
  elif [[ -x "${HOME}/development/flutter/flutter/bin/flutter" ]]; then
    FLUTTER_BIN="${HOME}/development/flutter/flutter/bin/flutter"
  else
    echo "Error: flutter CLI not found. Set FLUTTER_BIN or add flutter to PATH." >&2
    exit 1
  fi
fi

DART_DEFINES=()
if [[ -n "${SUPABASE_URL:-}" ]]; then
  DART_DEFINES+=("--dart-define=SUPABASE_URL=${SUPABASE_URL}")
fi
if [[ -n "${SUPABASE_ANON_KEY:-}" ]]; then
  DART_DEFINES+=("--dart-define=SUPABASE_ANON_KEY=${SUPABASE_ANON_KEY}")
fi

echo "Building pure static Flutter Web bundle with --base-href=${BASE_HREF} ..."
cd "${REPO_ROOT}"
"${FLUTTER_BIN}" build web --release --base-href="${BASE_HREF}" ${DART_DEFINES[@]+"${DART_DEFINES[@]}"}

echo "Packaging static subfolder bundle into ${OUT_DIR} ..."
rm -rf "${OUT_DIR}"
mkdir -p "${OUT_DIR}"
cp -a "${REPO_ROOT}/build/web/." "${OUT_DIR}/"

# Isolate the subfolder from root public-site rewrite rules (e.g. WordPress)
cat > "${OUT_DIR}/.htaccess" <<EOF
# Isolate ${BASE_HREF} from root public-site rewrite rules (e.g. WordPress)
<IfModule mod_rewrite.c>
    RewriteEngine Off
</IfModule>
EOF

cat <<EOF

Pure static bundle ready at:
  ${OUT_DIR}

Upload the contents of '${OUT_DIR}' to your hosting directory matching '${BASE_HREF}'
(e.g. public_html/${SLUG}/). Root public website files are untouched, and zero PHP
files are required on the web host.
EOF
