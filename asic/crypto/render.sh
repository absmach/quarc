#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -eo pipefail
source env.sh
openroad -no_init -threads 2 -exit /crypto/export.tcl </dev/null
/opt/orfs-python/bin/python3 /scripts/render_service.py
