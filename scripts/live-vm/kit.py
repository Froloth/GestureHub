#!/usr/bin/env python3
"""Run the live steps in the test virtual machine and act there as the person.

This host process sends no input to this Mac. It reaches the guest only through VMPal's command line.
The machine runs only while the steps run: `run` shuts it down unless --keep-running is given.

    kit.py setup --vm ID --kit DIR --mac-cu APP        guest set-up, once
    kit.py run --vm ID --kit DIR --mac-cu APP          all steps
    kit.py run --vm ID --kit DIR --mac-cu APP --step 4 one step
    kit.py run --vm ID --kit DIR --app GestureHub.app  a candidate
    kit.py compare A/results.json B/results.json
    kit.py stop --vm ID
"""
import argparse
import datetime
import json
import os
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import sys
import time

GUEST_SUPPORT = 'Library/Application Support/mac-cu'
GUEST_OLD = GUEST_SUPPORT + '/mac-cu.app'
EXTENSION_ORIGIN = 'chrome-extension://ifkhldnpkcfdbegecenabmnkjonmddng/'
STEP_TIMEOUT = 420


def cli():
    found = os.environ.get('VMPAL_CLI') or shutil.which('vmpal')
    if found:
        return [found] if Path(found).name == 'vmpal' else [found, '--cli']
    bundled = Path('/Applications') / 'VMPal.app/Contents/Helpers/VMPalMachine.app/Contents/MacOS/VMPalMachine'
    return [str(bundled), '--cli']


class Machine:
    def __init__(self, vm):
        self.vm = vm

    def run(self, *arguments, check=True, timeout=900):
        result = subprocess.run([*cli(), *arguments], capture_output=True, text=True, timeout=timeout)
        if check and result.returncode:
            raise RuntimeError(f'vmpal {" ".join(arguments[:3])}: {result.stderr.strip() or result.stdout.strip()}')
        return result

    def state(self):
        for row in json.loads(self.run('list', '--json').stdout).get('vms', []):
            if row.get('id') == self.vm:
                return str(row.get('state', ''))
        return ''

    def shell(self, script, check=True, timeout=900):
        return self.run('exec', self.vm, '--', '/bin/zsh', '-c', script, check=check, timeout=timeout)

    def copy_in(self, source, target):
        self.shell(f'rm -rf "$HOME"/{shlex.quote(target)}; mkdir -p "$HOME"/{shlex.quote(str(Path(target).parent))}')
        self.run('cp', str(source), f'{self.vm}:{target}')

    def start(self):
        if 'running' not in self.state().lower():
            reason = blocked(booting=True)
            if reason:
                raise SystemExit(f'not starting the virtual machine: {reason}')
            front = frontmost()
            self.run('start', self.vm, '--background', '--wait')
            print(f'started; front application on this Mac before "{front}", after "{frontmost()}"')
            # Input reaches the guest only about a minute after a boot.
            time.sleep(60)
        self.shell('true')
        self.show()

    def show(self):
        """Screen and input tools of a macOS guest need its window, and `start --background` opens none."""
        if json.loads(self.run('ui', self.vm, 'status').stdout).get('available'):
            return
        front = frontmost()
        self.run('show', self.vm)
        time.sleep(3)
        print(f'window opened; front application on this Mac before "{front}", after "{frontmost()}"')

    def stop(self):
        self.run('stop', self.vm, check=False)
        print('state after stop:', self.state())


def blocked(booting):
    """Why the machine must not run now, or ''. Other work on this Mac comes first."""
    floor = int(os.environ.get('LIVE_VM_MIN_FREE_MEMORY', '35'))
    if booting and floor and shutil.which('memory_pressure'):
        report = subprocess.run(['memory_pressure', '-Q'], capture_output=True, text=True).stdout
        free = re.search(r'free percentage: (\d+)%', report)
        if free and int(free[1]) < floor:
            return f'free memory is {free[1]} %, below {floor} %'
    if not shutil.which('eyebuild'):
        return ''
    status = subprocess.run(['eyebuild', 'lock', 'status'], capture_output=True, text=True, errors='replace').stdout
    lock = (status.splitlines() or [''])[0]
    holder = lock.split('|')[1].split() if '|' in lock else []
    names = set(filter(None, os.environ.get('LIVE_VM_NOT_WHILE', 'gates').split(',')))
    return lock if names & set(holder) else ''


def frontmost():
    front = subprocess.run(['lsappinfo', 'front'], capture_output=True, text=True).stdout.strip()
    name = subprocess.run(['lsappinfo', 'info', '-only', 'name', front], capture_output=True, text=True).stdout
    return name.split('"')[1] if name.count('"') >= 2 else name.strip()[:40]


def person(machine, request):
    """One action of the person, as hardware events in the guest."""
    kind = request['do']
    try:
        if kind == 'key':
            machine.run('ui', machine.vm, 'key', request['keys'], '--observe', 'none')
        elif kind == 'click':
            # The default screenshot space is 1280 wide; the request is in guest points.
            scale = 1280 / request['screenWidth']
            machine.run('ui', machine.vm, 'click', str(round(request['x'] * scale)), str(round(request['y'] * scale)),
                        '--observe', 'none')
        elif kind == 'type':
            machine.run('ui', machine.vm, 'type', request['text'], '--observe', 'none')
        else:
            raise RuntimeError(f'unknown action {kind}')
        return 'ok'
    except (RuntimeError, subprocess.TimeoutExpired) as error:
        return str(error).splitlines()[0][:200]


def push(machine, args):
    kit = args.kit.resolve()
    # The brackets keep `pkill -f` from matching the shell that runs it.
    machine.shell('pkill -f "livekit/kit/drive[r]"; mkdir -p "$HOME/livekit/ack" "$HOME/Applications"; true')
    machine.copy_in(kit, 'livekit/kit')
    machine.copy_in(kit / 'fixtures', 'Applications/LiveKit')
    if args.mac_cu:
        machine.shell('pkill -f "mac-cu.app/Contents/MacOS/mac-c[u]"; true')
        machine.copy_in(args.mac_cu.resolve(), GUEST_OLD)
    if args.app:
        machine.shell('pkill -x GestureHub; true')
        machine.run('exec', machine.vm, '--', '/bin/rm', '-rf', '/Applications/GestureHub.app')
        machine.run('cp', str(args.app.resolve()), f'{machine.vm}:/Applications/GestureHub.app')
    tool = '/Applications/GestureHub.app/Contents/MacOS/mac-cu' if args.app else f'$HOME/{GUEST_OLD}/Contents/MacOS/mac-cu'
    if args.extension:
        machine.copy_in(args.extension.resolve(), GUEST_SUPPORT + '/chrome-extension')
    # The native messaging host of the extension is the executable under test.
    manifest = json.dumps(dict(name='com.kakao.mac_cu', description='mac-cu', path='TOOL', type='stdio',
                               allowed_origins=[EXTENSION_ORIGIN]))
    hosts = '$HOME/Library/Application Support/Google/Chrome/NativeMessagingHosts'
    written = machine.shell(f'mkdir -p "{hosts}" && printf %s {shlex.quote(manifest)} | sed "s|TOOL|{tool}|" > "{hosts}/com.kakao.mac_cu.json"',
                            check=False)
    if written.returncode:
        print(f'the native messaging manifest was not written: {written.stderr.strip() or written.stdout.strip()}')


def run_step(machine, step, args, folder):
    options = ['--step', step]
    if args.fault:
        options += ['--fault', args.fault]
    if getattr(args, 'only', None):
        options += ['--only', args.only]
    if getattr(args, 'hold_own_reads', False):
        options += ['--hold-own-reads']
    script = 'exec /usr/bin/caffeinate -dimsu "$HOME/livekit/kit/driver" "$@"'
    if args.app:
        options += ['--app', '/Applications/GestureHub.app',
                    '--tool', '/Applications/GestureHub.app/Contents/MacOS/mac-cu',
                    '--gesturectl', '/Applications/GestureHub.app/Contents/MacOS/gesturectl']
    command = [*cli(), 'exec', machine.vm, '--timeout', f'{STEP_TIMEOUT}s', '--', '/bin/zsh', '-c', script, 'driver', *options]
    result, began = None, time.time()
    with (folder / f'step-{step}.log').open('w') as log:
        process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        for line in process.stdout:
            log.write(line)
            log.flush()
            if line.startswith('@@LIVE '):
                message = json.loads(line[len('@@LIVE '):])
                if message['type'] == 'person':
                    answer = person(machine, message)
                    log.write(f'person {message["do"]}: {answer}\n')
                    machine.shell(f'printf %s {shlex.quote(answer)} > "$HOME/livekit/ack/{message["id"]}"', check=False)
                elif message['type'] == 'result':
                    result = message
            elif line.startswith(('PASS ', 'FAIL ', 'SKIP ')):
                print('  ' + line.rstrip()[:220], flush=True)
        process.wait()
    if result is None:
        result = dict(step=step, title='', status='fail', seconds=int(time.time() - began),
                      checks=[dict(name='the driver reported a result', status='fail',
                                   evidence=f'exit {process.returncode}; see step-{step}.log')])
    if result['status'] == 'fail':
        machine.run('ui', machine.vm, 'screenshot', '-o', str(folder / f'step-{step}.jpg'), check=False)
        machine.run('cp', f'{machine.vm}:livekit/run', str(folder / f'step-{step}-run'), check=False)
    return result


def setup(args):
    machine = Machine(args.vm)
    machine.start()
    push(machine, args)
    script = Path(__file__).resolve().parent / 'guest-setup.sh'
    machine.copy_in(script, 'livekit/guest-setup.sh')
    print(machine.shell('/bin/zsh "$HOME/livekit/guest-setup.sh"', timeout=900).stdout)


def run(args):
    machine = Machine(args.vm)
    machine.start()
    stamp = datetime.datetime.now().strftime('%m%d-%H%M%S')
    folder = (args.results or args.kit.resolve().parent / f'results-{stamp}').resolve()
    folder.mkdir(parents=True, exist_ok=True)
    push(machine, args)
    listing = machine.shell('"$HOME/livekit/kit/driver" --list').stdout.strip().splitlines()
    known = [line.split('\t')[0] for line in listing]
    chosen = args.step or known
    unknown = [s for s in chosen if s not in known]
    if unknown:
        raise SystemExit(f'unknown step {unknown}; known: {known}')
    results, began, reason = [], time.time(), ''
    try:
        for step in chosen:
            reason = blocked(booting=False)
            if reason:
                print(f'stopping before step {step}: {reason}', flush=True)
                break
            print(f'step {step}', flush=True)
            result = run_step(machine, step, args, folder)
            results.append(result)
            print(f'step {step}: {result["status"]} in {result["seconds"]} s', flush=True)
            (folder / 'results.json').write_text(json.dumps(results, indent=1, sort_keys=True))
    finally:
        print(f'{len(results)} steps in {int(time.time() - began)} s; results in {folder}')
        if reason or not args.keep_running:
            machine.stop()
    if reason:
        return 2
    return 1 if any(r['status'] == 'fail' for r in results) else 0


def verdicts(path):
    return {(r['step'], c['name']): c['status'] for r in json.loads(Path(path).read_text()) for c in r['checks']}


def compare(first, second):
    a, b = verdicts(first), verdicts(second)
    different = sorted(k for k in a.keys() | b.keys() if a.get(k) != b.get(k))
    for key in different:
        print(f'{key[0]} {key[1]}: {a.get(key, "absent")} -> {b.get(key, "absent")}')
    print(f'{len(a)} and {len(b)} checks, {len(different)} differ')
    return 1 if different else 0


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest='command', required=True)
    for name in ('run', 'setup', 'push', 'stop'):
        sub = commands.add_parser(name)
        sub.add_argument('--vm', default=os.environ.get('LIVE_VM'), required=not os.environ.get('LIVE_VM'))
        if name == 'stop':
            continue
        sub.add_argument('--kit', type=Path, required=True, help='The --out folder of build.py.')
        sub.add_argument('--mac-cu', type=Path, help='The original mac-cu.app, installed where its client expects it.')
        sub.add_argument('--app', type=Path, help='The candidate GestureHub.app. It becomes the product under test.')
        sub.add_argument('--extension', type=Path, help='The chrome-extension folder of the product under test.')
        if name == 'run':
            sub.add_argument('--step', action='append', help='Repeat for several steps. The default is all steps.')
            sub.add_argument('--fault', choices=['double', 'losekeyup'], help='Plant a fault in the fixture.')
            sub.add_argument('--hold-own-reads', action='store_true', help='Do not let the product read GestureHub itself.')
            sub.add_argument('--results', type=Path)
            sub.add_argument('--keep-running', action='store_true', help='Do not shut the machine down afterwards.')
    sub = commands.add_parser('compare')
    sub.add_argument('first', type=Path)
    sub.add_argument('second', type=Path)
    args = parser.parse_args()
    if args.command == 'compare':
        return compare(args.first, args.second)
    if args.command == 'stop':
        Machine(args.vm).stop()
        return 0
    if args.command == 'setup':
        setup(args)
        return 0
    if args.command == 'push':
        machine = Machine(args.vm)
        machine.start()
        push(machine, args)
        return 0
    return run(args)


if __name__ == '__main__':
    sys.exit(main())
