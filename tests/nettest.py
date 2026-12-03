#!/usr/bin/env python3
"""Several programs share one fileblock: tests/testnet work, all at once."""
import subprocess, sys, os, tempfile, shutil
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
exe = os.path.join(root, 'build', 'testnet')
procs_n = int(sys.argv[1]) if len(sys.argv) > 1 else 5
ops = sys.argv[2] if len(sys.argv) > 2 else '300'
bad = 0
# record locks between two programs
d = tempfile.mkdtemp(); name = os.path.join(d, 'NET')
subprocess.check_call([exe, 'make', name])
a = subprocess.Popen([exe, 'hold', name], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
a.stdout.readline()
r = subprocess.run([exe, 'try', name], capture_output=True, text=True)
print('record locks:', (r.stdout + r.stderr).strip())
if r.returncode != 0: bad += 1
a.communicate('\n')
shutil.rmtree(d)
for save, rl in (('0', '0'), ('1', '0'), ('0', '1'), ('1', '1')):
    d = tempfile.mkdtemp()
    name = os.path.join(d, 'NET')
    subprocess.check_call([exe, 'make', name])
    ps = [subprocess.Popen([exe, 'work', name, str(i + 1), ops, save, rl],
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
          for i in range(procs_n)]
    total = 0
    for p in ps:
        out = p.communicate()[0].strip()
        if p.returncode != 0:
            print('worker failed:', out); bad += 1
        else:
            total += int(out.split()[-1])
    r = subprocess.run([exe, 'check', name, str(total)], capture_output=True, text=True)
    print('save=%s readlock=%s: %d workers, %d records: %s' % (save, rl, procs_n, total, (r.stdout + r.stderr).strip()))
    if r.returncode != 0: bad += 1
    chk = subprocess.run([sys.executable, '-I', os.path.join(root, 'tests', 'btfcheck.py'), '--minfill', name],
                         capture_output=True, text=True)
    print('   ', chk.stdout.strip().splitlines()[-1] if chk.stdout.strip() else chk.stderr.strip())
    if ' OK' not in chk.stdout: bad += 1
    shutil.rmtree(d)
# a program killed in the middle of its work: save mode rolls its change back
import time, signal
for rnd in range(6):
    d = tempfile.mkdtemp(); name = os.path.join(d, 'NET')
    subprocess.check_call([exe, 'make', name])
    ps = [subprocess.Popen([exe, 'work', name, str(i + 1), '4000', '1', '0'],
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True) for i in range(4)]
    time.sleep(0.15 + 0.07 * rnd)
    ps[0].send_signal(signal.SIGKILL)
    ps[0].communicate()
    time.sleep(0.2)
    for p in ps[1:]:
        p.send_signal(signal.SIGKILL)
        p.communicate()
    # one more program must be able to open it and the structure must be sound
    r = subprocess.run([exe, 'work', name, '9', '20', '1', '0'], capture_output=True, text=True)
    chk = subprocess.run([sys.executable, '-I', os.path.join(root, 'tests', 'btfcheck.py'), '--minfill', name],
                         capture_output=True, text=True)
    ok = r.returncode == 0 and ' OK' in chk.stdout
    print('killed programs, round %d: %s' % (rnd, 'OK' if ok else 'FAIL ' + r.stdout.strip() + chk.stdout.strip()))
    if not ok: bad += 1
    shutil.rmtree(d)
sys.exit(1 if bad else 0)
