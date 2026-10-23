#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Fails if a tracked Dart source file lacks the SPDX header.
set -euo pipefail
cd "$(dirname "$0")/.."
status=0
while IFS= read -r f; do
  if ! head -n 3 "$f" | grep -q 'SPDX-License-Identifier: AGPL-3.0-or-later' ||
     ! head -n 3 "$f" | grep -q 'SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors'; then
    echo "missing SPDX header: $f"
    status=1
  fi
done < <(git ls-files --cached --others --exclude-standard '*.dart')
exit $status
