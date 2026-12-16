"""Read-only Linux storage evidence, embedded in the curl|bash endpoint at build time."""
import argparse
import json
import os
import stat
import subprocess
import tempfile
import time


def quoted(value):
    # Escape control characters, including terminal escape sequences and newlines.
    return json.dumps(str(value), ensure_ascii=True)


def deleted_open(path=None, proc='/proc', seconds=10, descriptor_limit=50000, file_limit=500):
    if path and not os.path.isdir(path):
        raise ValueError('Choose an existing directory.')
    device = os.stat(path).st_dev if path else None
    end = time.monotonic() + seconds
    files = {}
    counts = dict(processes=0, descriptors=0, inaccessible=0, raced=0)
    capped = False
    with os.scandir(proc) as processes:
        for process in processes:
            if not process.name.isdigit():
                continue
            if time.monotonic() >= end:
                capped = True
                break
            counts['processes'] += 1
            try:
                with open(os.path.join(process.path, 'comm'), errors='replace') as stream:
                    command = stream.read(256).strip()
                with os.scandir(os.path.join(process.path, 'fd')) as descriptors:
                    for entry in descriptors:
                        if counts['descriptors'] >= descriptor_limit or time.monotonic() >= end:
                            capped = True
                            break
                        counts['descriptors'] += 1
                        try:
                            info = os.stat(entry.path)
                            if not stat.S_ISREG(info.st_mode) or info.st_nlink != 0:
                                continue
                            if device is not None and info.st_dev != device:
                                continue
                            key = (info.st_dev, info.st_ino)
                            if key not in files:
                                if len(files) >= file_limit:
                                    capped = True
                                    break
                                files[key] = dict(device=info.st_dev, inode=info.st_ino,
                                                  logical=info.st_size, allocated=info.st_blocks * 512,
                                                  name=os.readlink(entry.path), owners=[], references=0)
                            record = files[key]
                            record['references'] += 1
                            if len(record['owners']) < 8:
                                record['owners'].append(dict(pid=int(process.name), fd=entry.name, command=command))
                        except PermissionError:
                            counts['inaccessible'] += 1
                        except OSError:
                            counts['raced'] += 1
                if capped:
                    break
            except PermissionError:
                counts['inaccessible'] += 1
            except OSError:
                counts['raced'] += 1
    return dict(files=sorted(files.values(), key=lambda f: f['allocated'], reverse=True),
                counts=counts, capped=capped, allocated=sum(f['allocated'] for f in files.values()))


def command_evidence(args, seconds):
    # stderr can be large on a permission-restricted tree; do not retain it all in RAM.
    with tempfile.TemporaryFile() as errors:
        try:
            result = subprocess.run(args, stdout=subprocess.PIPE, stderr=errors, timeout=seconds,
                                    env=dict(os.environ, LC_ALL='C'), check=False)
            status = 'complete' if result.returncode == 0 else 'incomplete (exit %s)' % result.returncode
            output = result.stdout.decode(errors='replace')[:8192]
        except subprocess.TimeoutExpired as exc:
            status = 'incomplete (time limit)'
            output = (exc.stdout or b'').decode(errors='replace')[:8192]
        except OSError as exc:
            return dict(status='unavailable', output='', errors=str(exc))
        errors.seek(0)
        detail = errors.read(4096).decode(errors='replace')
    return dict(status=status, output=output, errors=detail)


def mount_for(path, mountinfo='/proc/self/mountinfo'):
    def decode(text):
        for code, char in [('040', ' '), ('011', '\t'), ('012', '\n'), ('134', '\\')]:
            text = text.replace('\\' + code, char)
        return text
    candidates = []
    with open(mountinfo, errors='replace') as stream:
        for line in stream:
            fields = line.split()
            if len(fields) < 6:
                continue
            mount = decode(fields[4])
            if path == mount or path.startswith(mount.rstrip('/') + '/'):
                candidates.append(mount)
    if not candidates:
        raise ValueError('Selected path has no visible mount entry.')
    return max(candidates, key=len)


def discrepancy(path, seconds=20):
    path = os.path.realpath(path)
    if not os.path.isdir(path):
        raise ValueError('Choose an existing directory.')
    mount = mount_for(path)
    print('Selected directory:', quoted(path))
    print('Visible mount:', quoted(mount))
    print('df accounts for the filesystem; du below accounts only for the selected directory.')
    if path != mount:
        print('PARTIAL SCOPE: select the mount root to compare a full directory tree with filesystem usage.')
    results = {}
    for label, args, duration in [
        ('Filesystem bytes', ['df', '-B1', '-P', '--', path], 5),
        ('Filesystem inodes', ['df', '-Pi', '--', path], 5),
        ('Directory allocated bytes', ['du', '-x', '-s', '-B1', '--', path], seconds),
    ]:
        result = command_evidence(args, duration)
        results[label] = result
        print('\n%s [%s]' % (label, result['status']))
        print(quoted(result['output']))
        if result['errors']:
            print('Evidence/errors (first 4096 bytes):', quoted(result['errors']))
    directory = results['Directory allocated bytes']
    if path == mount and directory['status'] == 'complete':
        try:
            allocated = int(directory['output'].split()[0])
            info = os.statvfs(path)
            filesystem_used = (info.f_blocks - info.f_bfree) * info.f_frsize
            print('\nObserved filesystem used bytes (statvfs):', filesystem_used)
            print('Directory allocated bytes (du):', allocated)
            print('Observed difference (filesystem used minus directory):', filesystem_used - allocated)
            print('Samples are not atomic; this difference is evidence, not a leak or reclaimable-space estimate.')
        except (OSError, ValueError, IndexError):
            print('Comparison unavailable: directory byte count or filesystem counters could not be read.')
    print('\nInterpretation: du stays on one device and counts allocated blocks, deduplicating hard links.')
    print('Bind mounts on the same device may still be traversed. Snapshots/CoW, compression, reserved blocks,')
    print('metadata, permissions, other mounts/namespaces and changing files can explain differences.')
    print('Reserved blocks affect available space; they are not automatically missing used space.')
    print('No automatic df-minus-du "leak" or reclaimable-space claim is made from incomplete/different scopes.')
    print('\nDeleted-open evidence on the selected filesystem (not limited to the selected directory):')
    show_deleted(deleted_open(path))
    return results


def show_deleted(report):
    print('Observed unique unlinked regular files:', len(report['files']))
    print('Observed retained allocation (bytes):', report['allocated'])
    print('Coverage:', json.dumps(report['counts'], sort_keys=True), '| cap/time limit reached:', report['capped'])
    for record in report['files']:
        print('\nAllocated %s B | logical %s B | device %s | inode %s | descriptor references %s' %
              (record['allocated'], record['logical'], record['device'], record['inode'], record['references']))
        print('Name:', quoted(record['name']))
        for owner in record['owners']:
            print('  PID %s | FD %s | process %s' % (owner['pid'], quoted(owner['fd']), quoted(owner['command'])))
        if record['references'] > len(record['owners']):
            print('  Additional owners omitted (first 8 shown).')
    print('\nVisibility is limited to this /proc, mount/PID namespaces and account permissions; files may race.')
    print('Only open file descriptors are inspected; mmap-only files and inaccessible processes can be missed.')
    print('Allocation is deduplicated by device/inode. CoW/shared blocks can overstate physical reclaimable bytes.')
    print('Closing one descriptor may not release space. Target contents are not read, descriptors are not closed and services are not restarted.')
    print('An empty or capped scan is not proof that no deleted-open files exist.')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('mode', choices=['deleted', 'discrepancy'])
    parser.add_argument('path', nargs='?')
    args = parser.parse_args()
    try:
        if args.path and not os.path.isabs(args.path):
            raise ValueError('Use an absolute directory path.')
        if args.mode == 'deleted':
            show_deleted(deleted_open(args.path))
        else:
            discrepancy(args.path or '/')
    except (OSError, ValueError) as exc:
        print('UNAVAILABLE:', quoted(exc))
        return 1
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
