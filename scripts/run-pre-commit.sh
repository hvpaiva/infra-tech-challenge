#!/usr/bin/env bash
set -euo pipefail

# Run pre-commit via a project .venv so the project does not depend on system pre-commit.
# Usage: scripts/run-pre-commit.sh [pre-commit args...]
# Example: scripts/run-pre-commit.sh run --all-files
#          scripts/run-pre-commit.sh install

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VENV="${REPO_ROOT}/.venv"
PYTHON="${PYTHON:-python3}"

cd "$REPO_ROOT"

if [[ ! -d "$VENV" ]]; then
    echo "Creating .venv and installing pre-commit..."
    "$PYTHON" -m venv "$VENV"
    "$VENV/bin/pip" install -q pre-commit
fi

if ! "$VENV/bin/pip" show pre-commit &>/dev/null; then
    "$VENV/bin/pip" install -q pre-commit
fi

# Use project-local cache so pre-commit works in restricted environments (e.g. CI)
export PRE_COMMIT_HOME="${REPO_ROOT}/.pre-commit-cache"
exec "$VENV/bin/pre-commit" "$@"
