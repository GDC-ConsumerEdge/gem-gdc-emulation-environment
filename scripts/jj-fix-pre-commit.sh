#!/bin/bash
# Copyright 2026 Google LLC
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     https://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

# Bridge `jj fix` (stdin -> stdout) to GEM's formatting pre-commit hooks.
# Runs pre-commit inside an isolated temporary Git repo so concurrent `jj fix`
# workers never touch the working copy and always honor .pre-commit-config.yaml.

set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "Usage: $0 <repo_root> <repo_relative_path>" >&2
  exit 2
fi

REPO_ROOT="$1"
REL_PATH="$2"

if ! command -v pre-commit >/dev/null 2>&1; then
  echo "ERROR: pre-commit is not on PATH. Install it before running 'jj fix'." >&2
  exit 1
fi

TMP_DIR=$(mktemp -d)
trap 'rm -rf "${TMP_DIR}"' EXIT

# Create an isolated Git repo so pre-commit resolves repo-relative rules cleanly
git init -q --template="" "${TMP_DIR}"

# Symlink repo configuration files read by formatting hooks unless fixing that file itself
for cfg in .pre-commit-config.yaml .mdformat.toml .yamlfmt LICENSE; do
  if [[ "${REL_PATH}" != "${cfg}" && -e "${REPO_ROOT}/${cfg}" ]]; then
    ln -s "${REPO_ROOT}/${cfg}" "${TMP_DIR}/${cfg}"
  fi
done

if [[ "${REL_PATH}" != "api/pyproject.toml" && -e "${REPO_ROOT}/api/pyproject.toml" ]]; then
  mkdir -p "${TMP_DIR}/api"
  ln -s "${REPO_ROOT}/api/pyproject.toml" "${TMP_DIR}/api/pyproject.toml"
fi

TARGET_FILE="${TMP_DIR}/${REL_PATH}"
mkdir -p "$(dirname "${TARGET_FILE}")"
cat > "${TARGET_FILE}"
cp "${TARGET_FILE}" "${TMP_DIR}/.jj-fix-before"

# Skip check-only linters and whole-repo hooks; keep all auto-fixing hooks from
# .pre-commit-config.yaml (trailing-whitespace, end-of-file-fixer, yamlfmt,
# mdformat, terraform_fmt, ruff --fix, ruff-format, addlicense).
SKIP_HOOKS=(
  check-yaml
  check-added-large-files
  gitleaks
  terraform_tflint
  terraform_validate
  ansible-lint
  golangci-lint
  conventional-pre-commit
  shellcheck
  unit-tests-terraform
  unit-tests-ansible
  unit-tests-golang
  unit-tests-python
)
SKIP_LIST=$(IFS=,; echo "${SKIP_HOOKS[*]}")

rc=0
output=$(cd "${TMP_DIR}" && SKIP="${SKIP_LIST}" pre-commit run --files "${REL_PATH}" 2>&1) || rc=$?

# pre-commit exits 1 when a formatter modifies a file; treat a modified file as
# success for `jj fix`, and only propagate an error when no fix was produced.
if [[ "${rc}" -ne 0 ]] && cmp -s "${TMP_DIR}/.jj-fix-before" "${TARGET_FILE}"; then
  echo "${output}" >&2
  exit "${rc}"
fi

cat "${TARGET_FILE}"
