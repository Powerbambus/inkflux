# SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Tests of tool/check_cla.py. Run: python3 -m unittest discover -s tool"""

import json
import tempfile
import unittest
from pathlib import Path

import check_cla


def data(**changes):
    base = {
        'accepted_versions': ['1.0'],
        'maintainers': ['Owner'],
        'bots': ['dependabot[bot]'],
        'signatures': [
            {'login': 'Alice', 'id': 1, 'cla_version': '1.0'},
            {'login': 'old-bob', 'id': 2, 'cla_version': '0.9'},
        ],
    }
    base.update(changes)
    return base


class MissingTest(unittest.TestCase):
    def test_signed_maintainer_and_bot_pass(self):
        self.assertEqual(
            check_cla.missing(data(), ['Alice', 'Owner', 'dependabot[bot]']), []
        )

    def test_logins_are_not_case_sensitive(self):
        self.assertEqual(check_cla.missing(data(), ['alice', 'OWNER']), [])

    def test_unknown_login_is_missing(self):
        self.assertEqual(check_cla.missing(data(), ['Alice', 'carol']), ['carol'])

    def test_signature_of_an_old_version_does_not_count(self):
        self.assertEqual(check_cla.missing(data(), ['old-bob']), ['old-bob'])

    def test_a_version_can_be_accepted_later(self):
        accepted = data(accepted_versions=['1.0', '0.9'])
        self.assertEqual(check_cla.missing(accepted, ['old-bob']), [])

    def test_empty_names_are_ignored(self):
        self.assertEqual(check_cla.missing(data(), ['', 'Alice']), [])


class LoadTest(unittest.TestCase):
    def write(self, content):
        directory = tempfile.mkdtemp()
        path = Path(directory) / 'cla.json'
        path.write_text(content if isinstance(content, str) else json.dumps(content))
        return path

    def test_a_valid_file_loads(self):
        self.assertEqual(check_cla.load(self.write(data()))['maintainers'], ['Owner'])

    def test_broken_json_is_an_error(self):
        with self.assertRaises(check_cla.ClaFileError):
            check_cla.load(self.write('{ not json'))

    def test_missing_file_is_an_error(self):
        with self.assertRaises(check_cla.ClaFileError):
            check_cla.load('/nonexistent/cla.json')

    def test_wrong_types_are_errors(self):
        for bad in (
            data(maintainers='Owner'),
            data(signatures={}),
            data(signatures=[{'login': 'x'}]),
            data(accepted_versions=[1]),
        ):
            with self.subTest(bad=bad):
                with self.assertRaises(check_cla.ClaFileError):
                    check_cla.load(self.write(bad))

    def test_main_fails_closed_on_a_broken_file(self):
        self.assertEqual(
            check_cla.main(['check_cla.py', str(self.write('[]')), 'Alice']), 1
        )

    def test_main_exit_codes(self):
        path = str(self.write(data()))
        self.assertEqual(check_cla.main(['check_cla.py', path, 'Alice']), 0)
        self.assertEqual(check_cla.main(['check_cla.py', path, 'carol']), 1)


if __name__ == '__main__':
    unittest.main()
