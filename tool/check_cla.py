#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Checks that every author of a pull request has signed the CLA.

  python3 tool/check_cla.py signatures/cla.json login1 login2 ...

The file lists the maintainers and bots (they need no signature) and the
recorded signatures. See docs/cla.md. The exit code is 1 if a login has no
valid entry or if the file is malformed, so a broken file never lets anyone
through.
"""

import json
import sys
from pathlib import Path

HOW_TO_SIGN = (
    'Please sign the CLA: write the sentence "I have read the CLA Document '
    'and I hereby sign the CLA" as a comment on this pull request. The '
    'maintainer records it, then this check turns green. See CLA.md and '
    'CONTRIBUTING.md.'
)


class ClaFileError(Exception):
    pass


def load(path):
    try:
        data = json.loads(Path(path).read_text())
    except (OSError, ValueError) as error:
        raise ClaFileError(f'Cannot read {path}: {error}') from error
    if not isinstance(data, dict):
        raise ClaFileError('The signature file must hold a JSON object')
    for key in ('accepted_versions', 'maintainers', 'bots'):
        value = data.get(key)
        if not isinstance(value, list) or not all(isinstance(v, str) for v in value):
            raise ClaFileError(f'"{key}" must be a list of strings')
    signatures = data.get('signatures')
    if not isinstance(signatures, list):
        raise ClaFileError('"signatures" must be a list')
    for entry in signatures:
        if not isinstance(entry, dict):
            raise ClaFileError('Every signature must be an object')
        for key in ('login', 'cla_version'):
            if not isinstance(entry.get(key), str) or not entry[key]:
                raise ClaFileError(f'A signature needs a "{key}": {entry}')
    return data


def missing(data, logins):
    """The logins that neither are exempt nor have signed an accepted version."""
    exempt = {name.lower() for name in data['maintainers'] + data['bots']}
    accepted = set(data['accepted_versions'])
    signed = {
        entry['login'].lower()
        for entry in data['signatures']
        if entry['cla_version'] in accepted
    }
    result = []
    for login in sorted({name for name in logins if name}):
        key = login.lower()
        if key not in exempt and key not in signed:
            result.append(login)
    return result


def main(argv):
    if len(argv) < 3:
        print(__doc__)
        return 2
    try:
        data = load(argv[1])
    except ClaFileError as error:
        print(f'::error title=CLA file::{error}')
        return 1
    unsigned = missing(data, argv[2:])
    if not unsigned:
        print('All authors have signed the CLA or need no signature.')
        return 0
    for login in unsigned:
        print(f'::error title=CLA not signed::{login} has not signed the CLA.')
    print(HOW_TO_SIGN)
    return 1


if __name__ == '__main__':
    sys.exit(main(sys.argv))
