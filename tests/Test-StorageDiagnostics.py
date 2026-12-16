"""Exercise retained-block accounting with actual unlinked/open files and bounded command failures."""
import contextlib
import importlib.util
import io
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('storage', ROOT / 'lin/helpers/StorageInspector.py')
storage = importlib.util.module_from_spec(spec)
spec.loader.exec_module(storage)


class StorageTests(unittest.TestCase):
    def test_unlinked_duplicates_and_zero_length(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            fdroot = root / '123' / 'fd'
            fdroot.mkdir(parents=True)
            (root / '123' / 'comm').write_text('process\x1b[31m\n')
            victim = root / 'secret\nfile'
            with victim.open('w+b') as handle:
                handle.write(b'x' * 8192)
                handle.flush()
                expected = os.fstat(handle.fileno()).st_blocks * 512
                victim.unlink()
                for name in ['3', '4']:
                    (fdroot / name).symlink_to('/proc/self/fd/%s' % handle.fileno())
                # A misleading filename suffix cannot make a linked file count as deleted.
                linked = root / 'linked (deleted)'
                linked.write_bytes(b'linked')
                (fdroot / '5').symlink_to(linked)
                zero = root / 'empty'
                with zero.open('wb') as empty:
                    zero.unlink()
                    (fdroot / '6').symlink_to('/proc/self/fd/%s' % empty.fileno())
                    result = storage.deleted_open(temp, proc=temp)
                    self.assertEqual(len(result['files']), 2)
                    self.assertEqual(result['allocated'], expected)
                    self.assertEqual(sum(f['references'] for f in result['files']), 3)
                    output = io.StringIO()
                    with contextlib.redirect_stdout(output):
                        storage.show_deleted(result)
                    self.assertNotIn('\x1b', output.getvalue())
                    self.assertEqual(storage.quoted('secret\nfile'), '"secret\\nfile"')
                self.assertEqual(len(storage.deleted_open(temp, proc=temp, descriptor_limit=0)['files']), 0)
                self.assertTrue(storage.deleted_open(temp, proc=temp, descriptor_limit=0)['capped'])
                self.assertTrue(storage.deleted_open(temp, proc=temp, seconds=0)['capped'])
                with patch.object(storage.os, 'stat', wraps=os.stat) as stat_call:
                    storage.deleted_open(temp, proc=temp)
                    self.assertTrue(stat_call.called)

    def test_sparse_file_is_not_logical_size_accounting(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / '1' / 'fd').mkdir(parents=True)
            (root / '1' / 'comm').write_text('sparse fixture')
            victim = root / 'sparse'
            with victim.open('w+b') as handle:
                handle.truncate(32 * 1024 * 1024)
                allocated = os.fstat(handle.fileno()).st_blocks * 512
                victim.unlink()
                (root / '1' / 'fd' / '3').symlink_to('/proc/self/fd/%s' % handle.fileno())
                report = storage.deleted_open(proc=temp)
                self.assertEqual(report['files'][0]['logical'], 32 * 1024 * 1024)
                self.assertEqual(report['allocated'], allocated)
                self.assertLess(report['allocated'], report['files'][0]['logical'])

    def test_permissions_are_partial_and_empty_not_clean(self):
        with tempfile.TemporaryDirectory() as temp:
            process = Path(temp) / '999'
            process.mkdir()
            (process / 'comm').write_text('denied')
            real_scan = os.scandir
            def scan(path):
                if str(path).endswith('/999/fd'):
                    raise PermissionError('fixture')
                return real_scan(path)
            with patch.object(storage.os, 'scandir', side_effect=scan):
                report = storage.deleted_open(proc=temp)
            self.assertEqual(report['counts']['inaccessible'], 1)
            self.assertEqual(report['allocated'], 0)

    def test_device_filter(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / '1' / 'fd').mkdir(parents=True)
            (root / '1' / 'comm').write_text('test')
            with tempfile.TemporaryFile() as f:
                (root / '1' / 'fd' / '4').symlink_to('/proc/self/fd/%s' % f.fileno())
                real_stat = os.stat
                def fake_stat(path):
                    if str(path) == temp:
                        class Device: st_dev = -1; st_mode = 0o40755
                        return Device()
                    return real_stat(path)
                with patch.object(storage.os, 'stat', side_effect=fake_stat):
                    self.assertEqual(storage.deleted_open(temp, proc=temp)['files'], [])

    def test_mount_paths_and_incomplete_du(self):
        with tempfile.TemporaryDirectory() as temp:
            info = Path(temp) / 'mountinfo'
            info.write_text('1 0 0:1 / / rw - ext4 root rw\n2 1 0:2 / /mnt/a\\040b rw - ext4 disk rw\n')
            self.assertEqual(storage.mount_for('/mnt/a b/folder', str(info)), '/mnt/a b')
            calls = []
            def evidence(args, seconds):
                calls.append((args, seconds))
                return dict(status='incomplete (time limit)' if args[0] == 'du' else 'complete',
                            output='123\tpath', errors='permission denied\x1b')
            output = io.StringIO()
            with patch.object(storage, 'mount_for', return_value='/'), patch.object(storage, 'command_evidence', side_effect=evidence), patch.object(storage, 'deleted_open', return_value=dict(files=[], allocated=0, counts={}, capped=True)), contextlib.redirect_stdout(output):
                storage.discrepancy(temp, seconds=2)
            self.assertEqual(calls[-1], (['du', '-x', '-s', '-B1', '--', temp], 2))
            self.assertIn('PARTIAL SCOPE', output.getvalue())
            self.assertIn('incomplete (time limit)', output.getvalue())
            self.assertNotIn('\x1b', output.getvalue())

    def test_command_timeout_and_missing_tool(self):
        self.assertIn('time limit', storage.command_evidence([sys.executable, '-c', 'import time;time.sleep(2)'], .05)['status'])
        self.assertEqual(storage.command_evidence(['/nonexistent-d0xd-tool'], 1)['status'], 'unavailable')

    def test_published_embed_and_registration(self):
        source = (ROOT / 'lin/helpers/StorageInspector.py').read_text().rstrip()
        assembled = (ROOT / 'lin/Linux-Toolkit.sh').read_text()
        self.assertTrue(source in assembled, 'Embedded storage helper is stale; run Sync-LinuxToolkit.ps1')
        self.assertEqual((ROOT / 'lin/Linux-Toolkit.sh').read_bytes(), (ROOT / 'lin/index.html').read_bytes())
        self.assertIn('deleted-open) lin_check_deleted_open', assembled)
        self.assertIn('storage-discrepancy) lin_check_storage_discrepancy', assembled)
        self.assertIn('4) lin_storage_menu', assembled)


if __name__ == '__main__':
    unittest.main()
