from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'scripts'))
from check_hosting_policy import main, scan


class HostingPolicyTests(unittest.TestCase):
    def test_clean_repository(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / 'README.md').write_text('offline dental app', encoding='utf-8')
            self.assertEqual(scan(root), [])
            self.assertEqual(main([tmp]), 0)

    def test_nested_vercel_manifest(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            folder = root / 'apps' / 'odontogram_web'
            folder.mkdir(parents=True)
            (folder / 'vercel.json').write_text('{}', encoding='utf-8')
            self.assertEqual(scan(root), ['apps/odontogram_web/vercel.json'])
            self.assertEqual(main([tmp]), 1)

    def test_vercel_directory(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / '.vercel').mkdir()
            self.assertEqual(scan(root), ['.vercel/'])

    def test_legacy_now_manifest(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / 'now.json').write_text('{}', encoding='utf-8')
            self.assertEqual(scan(root), ['now.json'])

    def test_ignores_untracked_build_dependencies(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / 'node_modules' / 'some_package').mkdir(parents=True)
            (root / 'node_modules' / 'some_package' / 'vercel.json').write_text('{}', encoding='utf-8')
            (root / 'dist').mkdir()
            (root / 'dist' / 'now.json').write_text('{}', encoding='utf-8')
            self.assertEqual(scan(root), [])


if __name__ == '__main__':
    unittest.main()
