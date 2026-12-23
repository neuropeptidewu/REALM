#!/bin/bash
# ============================================================
# setup_python_env.sh — one-time on MSI: provide a python that can
# import torch + scipy + numpy (needed by the SeedGNN stage).
#
# Usage (on an MSI login node):
#   bash setup/setup_python_env.sh
#
# IMPORTANT: MSI pre-installs a lot of software via the Lmod module
# system. This script CHECKS EXISTING PROVIDERS FIRST and only falls
# back to creating a venv if nothing on the system already works:
#   1. bare python3            (already has the deps? -> done, no install)
#   2. MSI pytorch module      (module load pytorch -> done, no install)
#   3. venv + pip (CPU torch)  (last resort only)
#
# The chosen provider is recorded in ~/.realm-eval-python.rc, which
# seedgnn.sbatch sources at runtime.
# ============================================================

set -uo pipefail

VENV=${VENV:-$HOME/venvs/seedgnn}
PYENV_RC=${PYENV_RC:-$HOME/.realm-eval-python.rc}

# Deps: torch+scipy+numpy (SeedGNN stage), ot+numba (GOAT stage)
have_deps() { python3 -c "import torch, scipy, numpy, ot, numba" 2>/dev/null; }

report() {
  echo ""
  echo "=== Verify ==="
  python3 - <<'EOF'
import torch, numpy, scipy, ot, numba
print("python:", __import__("sys").executable)
print("torch :", torch.__version__)
print("numpy :", numpy.__version__)
print("scipy :", scipy.__version__)
print("ot    :", ot.__version__)
print("numba :", numba.__version__)
EOF
  echo "Provider recorded in: $PYENV_RC"
}

# ---- 1. Does the system python already have everything? ----
if have_deps; then
  echo "System python3 already provides torch+scipy+numpy — nothing to install."
  echo "# realm-eval python provider: system python3 (pre-installed)" > "$PYENV_RC"
  report
  exit 0
fi

# ---- 2. Does MSI provide a pytorch module? ----
# Make the module command available in non-interactive shells too
# (MSI uses Tcl Environment Modules; keep the lmod path as a fallback).
if ! type module >/dev/null 2>&1; then
  # shellcheck disable=SC1091
  source /etc/profile.d/modules.sh 2>/dev/null \
    || source /etc/profile.d/lmod.sh 2>/dev/null || true
fi
if type module >/dev/null 2>&1; then
  if module -t avail pytorch 2>&1 | grep -qi pytorch; then
    echo "MSI provides a pytorch module — trying it (no installation)."
    if module load pytorch 2>/dev/null && have_deps; then
      echo "module load pytorch works."
      echo "module load pytorch" > "$PYENV_RC"
      report
      exit 0
    fi
    echo "pytorch module found but deps incomplete — falling through."
    module unload pytorch 2>/dev/null || true
  else
    echo "No pytorch module found (checked: module -t avail pytorch)."
  fi
else
  echo "module command not available — skipping module check."
fi

# ---- 3. Last resort: venv + pip (CPU torch) on a MODERN python ----
# The bare python3 on MSI nodes is 3.6 (CentOS7 era). A venv built from
# it gets torch <=1.5, which cannot read SeedGNN-model.pth (zip format
# v3 needs torch >=1.6). Build the venv from a python module >= 3.9.
PY_CANDIDATES=(
  "python3/3.12.4_anaconda2024.06-1_libmamba"
  "python3/3.10.9_anaconda2023.03_libmamba"
  "python/3.10.10-gcc-8.2.0-boc3bal"
)

py_minor() { python3 -c 'import sys; print("%d%02d" % sys.version_info[:2])' 2>/dev/null || echo 0; }

# An existing venv built from the old system python must be recreated.
if [ -f "$VENV/bin/activate" ]; then
  vver=$("$VENV/bin/python" -c 'import sys; print("%d%02d" % sys.version_info[:2])' 2>/dev/null || echo 0)
  if [ "$vver" -lt 309 ]; then
    echo "Existing venv uses python < 3.9 — removing and recreating: $VENV"
    rm -rf "$VENV"
  fi
fi

PY_MODULE=""
if [ ! -f "$VENV/bin/activate" ]; then
  if ! type module >/dev/null 2>&1; then
    echo "Error: module command unavailable — cannot load a modern python."
    exit 1
  fi
  for m in "${PY_CANDIDATES[@]}"; do
    if module load "$m" 2>/dev/null && [ "$(py_minor)" -ge 309 ]; then
      PY_MODULE="$m"
      break
    fi
    module unload "$m" 2>/dev/null || true
  done
  if [ -z "$PY_MODULE" ]; then
    echo "Error: none of the python module candidates provided python >= 3.9."
    echo "Check 'module -t avail python' and update PY_CANDIDATES."
    exit 1
  fi
  echo "Falling back to a dedicated venv: $VENV (from module $PY_MODULE, $(python3 -V))"
  python3 -m venv "$VENV"
else
  echo "Reusing existing venv: $VENV"
fi

# shellcheck disable=SC1090
source "$VENV/bin/activate"
pip install --upgrade pip
pip install torch --index-url https://download.pytorch.org/whl/cpu
pip install numpy scipy pot numba

# Runtime rc: the sbatch stages source this; it must re-load the python
# module (for shared libs) before activating the venv.
{
  echo "source /etc/profile.d/modules.sh 2>/dev/null || source /etc/profile.d/lmod.sh 2>/dev/null || true"
  [ -n "$PY_MODULE" ] && echo "module load $PY_MODULE 2>/dev/null || true"
  echo "source $VENV/bin/activate"
} > "$PYENV_RC"
report
