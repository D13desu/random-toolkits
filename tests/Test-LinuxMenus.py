#!/usr/bin/env python3
"""Exercise Bash menus with script stdin piped and key input on a separate tty."""
import fcntl
import os
import pathlib
import pty
import select
import struct
import subprocess
import termios
import time

ROOT = pathlib.Path(__file__).resolve().parents[1]
TOOLKIT = ROOT / 'lin/Linux-Toolkit.sh'


def run(script, steps, rows=40, columns=100, terminal_type='xterm', expected_codes=(0,)):
    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack('HHHH', rows, columns, 0, 0))
    original = termios.tcgetattr(slave)

    def terminal():
        os.setsid()
        fcntl.ioctl(1, termios.TIOCSCTTY, 0)

    proc = subprocess.Popen(['bash'], stdin=subprocess.PIPE, stdout=slave, stderr=slave,
                            preexec_fn=terminal, env={**os.environ, 'TERM': terminal_type, 'NO_COLOR': '1'})
    proc.stdin.write(script.encode())
    proc.stdin.close()
    output = b''
    consumed = 0
    line_mode = terminal_type == 'dumb' or columns < 60 or rows < 11
    deadline = time.monotonic() + 10
    try:
        for marker, keys in steps:
            while marker not in output[consumed:]:
                assert time.monotonic() < deadline, output
                if select.select([master], [], [], .1)[0]:
                    output += os.read(master, 65536)
            consumed = output.index(marker, consumed) + len(marker)
            if keys == b'RESIZE':
                line_mode = True
                fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack('HHHH', 30, 90, 0, 0))
                os.write(master, b'\x1b[B')
            else:
                if not line_mode:
                    # The prompt is printed just before Bash read switches tty modes.
                    # Sending DEL early lets canonical line discipline erase a digit
                    # instead of delivering the key to the menu. Wait for raw input.
                    while termios.tcgetattr(slave)[3] & (termios.ICANON | termios.ECHO):
                        assert time.monotonic() < deadline, output
                        time.sleep(.001)
                os.write(master, keys)
        while proc.poll() is None:
            assert time.monotonic() < deadline, output
            if select.select([master], [], [], .1)[0]:
                output += os.read(master, 65536)
        while select.select([master], [], [], .05)[0]:
            output += os.read(master, 65536)
        assert proc.returncode in expected_codes, output
        assert termios.tcgetattr(slave) == original, 'Menu left terminal modes changed'
        return output
    finally:
        if proc.poll() is None:
            proc.kill()
        proc.wait()
        os.close(master)
        os.close(slave)


fixture = f'''source '{TOOLKIT}'
lin_setup_colors
show_menu() {{
 lin_header 'Fixture'
 lin_menu_item 1 'First action'
 lin_menu_item 12 'Second action'
 lin_menu_item B 'Back'
 lin_menu_read
 printf '\\nRESULT:%s\\n' "$LIN_MENU_CHOICE"
}}
'''
output = run(fixture + 'show_menu\nshow_menu\n', [
    (b'Select: ', b'\x1b[B\n'), (b'RESULT:12', b'\n')])
assert output.count(b'RESULT:12') == 2, output
assert output.count(b'First action') == 3, 'Expected one repaint, plus two initial frames'
assert b'\x1b[2J' not in output, 'Arrow movement cleared the terminal'
print('PASS: Arrows repaint only changed rows; Enter and returning selection work with piped stdin')

for keys, expected in [(b'12\n', b'12'), (b'12\x7f', b'0'), (b'\x1b[F\n', b'B'),
                       (b'b', b'B'), (b'q', b'0'), (b'\x1b', b'0')]:
    output = run(fixture + 'show_menu\n', [(b'Select: ', keys)])
    assert b'RESULT:' + expected in output, output
print('PASS: Multidigit input, Backspace return, End, letter shortcuts and Escape return expected actions')

output = run(fixture + 'show_menu\n', [(b'Select: ', b'RESIZE'),
             (b'Terminal resized', b'12\n')])
assert b'RESULT:12' in output, output
print('PASS: Resize abandons stale cursor coordinates and accepts typed selection')

# This is the actual executable script on stdin, as used by curl | bash.
output = run(TOOLKIT.read_text(), [(b'Select: ', b'q'), (b'Select: ', b'\x1b'), (b'Select: ', b'\x7f'), (b'Select: ', b'\x03')], expected_codes=(130, -2))
assert ('LINUX TOOLKIT ' + (ROOT / 'lin/VERSION').read_text().strip()).encode() in output, output
print('PASS: Full toolkit runs from a pipe and quits with Ctrl+C from /dev/tty')

for options in [dict(rows=8), dict(columns=30), dict(terminal_type='dumb')]:
    output = run(fixture + 'show_menu\n', [(b'Select: ', b'12\n')], **options)
    assert b'RESULT:12' in output, output
    assert b'\x1b' not in output, output
print('PASS: Small and dumb terminals retain typed selection without cursor escape sequences')

# Verify physical cursor destinations, not only returned choices and repaint counts.
output = run(fixture + 'show_menu\n', [(b'Select: ', b'\x1b[B\x1b[B\n')])
assert b'RESULT:B' in output, output
# xterm terminfo: sc=ESC7, rc=ESC8, cuu1=ESC[A. Repaint starts from the prompt;
# three menu rows plus the help line place rows 0,1,2 at distances 4,3,2.
segments = output.split(b'\x1b7')[1:]
assert len(segments) == 4, output
up_counts = [segment.split(b'\x1b8', 1)[0].count(b'\x1b[A') for segment in segments]
assert up_counts == [4, 3, 3, 2], up_counts
print('PASS: Two Down presses repaint rows 0/1 then 1/2 at distinct physical cursor positions')

# New diagnostics remain inside the existing Storage submenu and reuse its arrow engine.
storage_fixture = f'''source '{TOOLKIT}'
lin_setup_colors
lin_check_storage_performance() {{ printf 'PERFORMANCE_DISPATCHED\\n'; }}
lin_pause() {{ :; }}
lin_storage_menu
'''
output = run(storage_fixture, [(b'Select: ', b'4\n'), (b'PERFORMANCE_DISPATCHED', b'b')])
assert b'Storage diagnostics' in output and b'PERFORMANCE_DISPATCHED' in output, output
print('PASS: Existing Storage submenu dispatches performance and returns with B')

device_fixture = f'''source '{TOOLKIT}'
lin_setup_colors
lin_has() {{ return 0; }}
lin_require_root() {{ return 0; }}
lin_storage_valid_device() {{ [[ $1 == /dev/fixtureDisk0 || $1 == /dev/fixtureDisk1 ]]; }}
lsblk() {{ printf '/dev/fixtureDisk0 disk 1T\\n/dev/fixtureDisk1 disk 2T\\n'; }}
lin_smart_read_device() {{ printf 'SMART_SELECTED:%s\\n' "$1"; }}
lin_check_device_health
'''
output = run(device_fixture, [(b'Select: ', b'\x1b[B\n')])
assert b'SMART_SELECTED:/dev/fixtureDisk1' in output, output
print('PASS: SMART device selection uses arrow navigation and passes only the selected disk')
