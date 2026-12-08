#!/usr/bin/env bash
set -euo pipefail

# Packages Flutter Web + PHP backend into a self-contained subfolder bundle
# (defaulting to /dojo/ -> dist/dojo/) so it can be uploaded into public_html/dojo/
# without touching any public website root files or root .htaccess rules.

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

echo "Building Flutter Web with --base-href=${BASE_HREF} ..."
cd "${REPO_ROOT}"
"${FLUTTER_BIN}" build web --release --base-href="${BASE_HREF}"

echo "Packaging subfolder bundle into ${OUT_DIR} ..."
rm -rf "${OUT_DIR}"
mkdir -p "${OUT_DIR}/api"

cp -a "${REPO_ROOT}/build/web/." "${OUT_DIR}/"
cp -a "${REPO_ROOT}/server/api/." "${OUT_DIR}/api/"
cp "${REPO_ROOT}/server/.htaccess" "${OUT_DIR}/.htaccess"
cp "${REPO_ROOT}/server/.htaccess" "${OUT_DIR}/api/.htaccess"
cp "${REPO_ROOT}/server/config.example.php" "${OUT_DIR}/config.example.php"
cp "${REPO_ROOT}/server/schema.sql" "${OUT_DIR}/schema.sql"

cat <<EOF

Bundle ready at:
  ${OUT_DIR}

Upload the contents of '${OUT_DIR}' to your hosting directory matching '${BASE_HREF}'
(e.g. public_html/${SLUG}/). Root public website files are untouched.
Configure secrets in '${OUT_DIR}/config.php' or outside public_html as 'dojo_config.php'.
EOF
