#!/usr/bin/env python3
"""XSim steps shared by the language-specific regression runners.

Each runner keeps its own compile step (file lists, renamed copies, constants check)
and calls this module for the rest: xelab and xsim per test under a wall-clock
limit, judging the console, and writing validation.json for every run, passing or
not.  A saved validation.json is checked against the current tree with

    python3 tools/sim_runner.py verify build/vhdl_validation/run_xxx/validation.json

which re-reads the hashed sources, the compile logs and the per-test logs kept next to
the report, and the agreement of status, counts, selection and problems with the
per-test results.  The recorded run_folder is not checked, because evidence copies of a
report are read from another folder than the one the run used.

Test status (only PASS counts as passed; a run passes only when every registered
test passes):
    PASS           exactly one "TEST PASS <name>" line, then $finish or $stop,
                   and none of the conditions below
    FAIL           the test reported a failure: TEST FAIL, Error:, Failure:, Fatal:
                   or a failed concurrent assertion, and no SIM_ERROR condition below
    TIMEOUT        a tool passed its wall-clock limit; its process group was killed
    COMPILE_ERROR  xvhdl or xvlog failed, so no test could run
    ELAB_ERROR     xelab failed
    SIM_ERROR      xsim failed outside the test's own checks: exit code, no exit line,
                   "terminated in an unexpected manner" (exit code 0 after a crash),
                   a run-time ERROR or FATAL on a line other than a failed assertion,
                   an input file that could not be read, or processes left behind.
                   Judged before FAIL: a run the simulator spoiled is not trustworthy
                   enough to be counted as a detected defect.  A data file named in the
                   compiled sources but missing from the run folder stops the run before
                   compiling: every test is then SKIP and the run is SIM_ERROR,
                   because XSim reads a missing file without any message.
    INCOMPLETE     xsim ended normally without the PASS line and end call above
    SKIP           not run: not selected, compile failure, missing data file or --fail-fast
Warnings: "Warning:", "Note:" and "Info:" lines come from the test bench itself and
are counted only.  Simulator "WARNING:" lines are kept in the result, except an
input file that could not be read, which is a SIM_ERROR.
XSim says nothing when $readmemh gets fewer words than the array or x/z digits;
the test bench has to check the data it loads.
"""
from collections import Counter
from datetime import datetime, timezone
from pathlib import Path
from typing import NamedTuple
import argparse
import hashlib
import importlib
import json
import os
import re
import signal
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
VIVADO_BIN = Path(os.environ.get('VIVADO_BIN', '/tools/Xilinx/Vivado/2024.2/bin'))
TOOL = 'Vivado/XSim 2024.2'
NOTE = 'Simulation only; no synthesis, implementation, or hardware measurements.'
STATUSES = ('PASS', 'FAIL', 'TIMEOUT', 'COMPILE_ERROR', 'ELAB_ERROR', 'SIM_ERROR', 'INCOMPLETE', 'SKIP')
# Run status when tests disagree: the first status present wins.  SKIP makes the run INCOMPLETE.
RUN_ORDER = ('ELAB_ERROR', 'SIM_ERROR', 'TIMEOUT', 'FAIL', 'INCOMPLETE', 'SKIP')

# Wall-clock limit for one compile command (xvhdl or xvlog), in seconds.
# max(60, ceil(5 x slowest of 3 measured runs)); see docs/evidence/f2_stage1_2026-12-11.
COMPILE_S = 60

EXIT_LINE = re.compile(r'^INFO: \[Common 17-206\] Exiting xsim', re.M)
END_LINE = re.compile(r'^\$(finish|stop) called at time')
END_TIME = re.compile(r'^\$(?:finish|stop) called at time : ([\d.]+ \w+)', re.M)
SIMULATOR_CRASH = ('The simulator has terminated in an unexpected manner', 'Simulation engine not responding')
DATA_FILE = re.compile(r'"([\w.-]+\.(?:mem|hex|txt|dat|bin|csv))"')
CONCURRENT_ASSERTION = 'ERROR: Assertion failed'
TEST_BENCH_FAILURE = re.compile(r'^(Error|Failure|Fatal): ')
INPUT_FILE_PROBLEM = re.compile(r'^WARNING: File .* cannot be opened')
TEST_BENCH_MESSAGE = re.compile(r'^(Note|Info|Warning): ')


class Test(NamedTuple):
    """One registered test: test bench source and wall-clock limits in seconds."""
    path: str
    elab_s: int
    sim_s: int


def sha256(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def hash_inputs(paths):
    return {Path(p).relative_to(ROOT).as_posix(): sha256(p) for p in paths}


def check_tools():
    for executable in ('xvhdl', 'xvlog', 'xelab', 'xsim'):
        if not (VIVADO_BIN / executable).is_file():
            raise SystemExit(f'Missing Vivado tool: {VIVADO_BIN / executable}')


def new_run_folder(relative):
    """A new, empty folder for one run, so no file of an earlier run can be judged."""
    build = ROOT / relative
    build.mkdir(parents=True, exist_ok=True)
    folder = Path(tempfile.mkdtemp(prefix='run_', dir=build))
    print(f'XSim work directory: {folder}', flush=True)
    return folder


def group_left(group):
    """True when a process of the group is still there 5 s after the tool returned.

    Such processes are killed.  XSim leaves none when it ends or is killed as a group.
    """
    deadline = time.monotonic() + 5
    while True:
        try:
            os.killpg(group, 0)
        except ProcessLookupError:
            return False
        if time.monotonic() > deadline:
            os.killpg(group, signal.SIGKILL)
            return True
        time.sleep(0.1)


def execute(command, folder, log, limit):
    """Run one tool in its own process group and write its console to log.

    When the wall-clock limit passes, the whole group (xsim and its xsimk child) is
    killed and the console up to that moment is kept.
    """
    start = time.monotonic()
    process = subprocess.Popen([str(x) for x in command], cwd=folder, text=True, errors='replace',
                               stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                               stderr=subprocess.STDOUT, start_new_session=True)
    timed_out = False
    try:
        output, _ = process.communicate(timeout=limit)
    except subprocess.TimeoutExpired:
        timed_out = True
        try:
            os.killpg(process.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        output, _ = process.communicate()
    left = group_left(process.pid)
    log.write_text(output, encoding='utf-8')
    return dict(returncode=process.returncode, output=output, timed_out=timed_out, left=left,
                limit_s=limit, wall_s=round(time.monotonic() - start, 2))


def first_error(output):
    for line in output.splitlines():
        if 'ERROR:' in line or 'FATAL' in line:
            return line.strip()
    lines = [line.strip() for line in output.splitlines() if line.strip()]
    return lines[-1] if lines else 'no output'


def judge_tool(result, error_status):
    """Status of a compile or elaboration step: (None, '') when it succeeded."""
    if result['timed_out']:
        return 'TIMEOUT', f'wall-clock limit {result["limit_s"]} s passed; process group killed'
    if result['returncode'] or 'ERROR:' in result['output'] or 'FATAL' in result['output']:
        return error_status, f'exit code {result["returncode"]}: {first_error(result["output"])}'
    if result['left']:
        return error_status, 'processes left after the tool ended'
    return None, ''


def judge_simulation(result, name):
    """Status of one xsim run from its exit and console; the rules are checked in order."""
    output = result['output']
    lines = output.splitlines()
    if result['timed_out']:
        return 'TIMEOUT', f'wall-clock limit {result["limit_s"]} s passed; process group killed'
    if result['returncode']:
        return 'SIM_ERROR', f'xsim exit code {result["returncode"]}'
    if result['left']:
        return 'SIM_ERROR', 'xsim processes left after it ended'
    for line in lines:
        if line.startswith(SIMULATOR_CRASH):
            return 'SIM_ERROR', line.strip()
    if not EXIT_LINE.search(output):
        return 'SIM_ERROR', 'no "Exiting xsim" line: the simulator did not end normally'
    # A simulator error is judged before a failed assertion: an engine fault spoils the whole
    # console, so the run must not be counted as a detected defect.  "ERROR:" is looked for
    # anywhere in the line, not only at its head, as the earlier runners did; narrowing it to the
    # head would drop errors that XSim prints behind a prefix.
    for line in lines:
        if line.startswith(CONCURRENT_ASSERTION):
            continue
        if 'ERROR:' in line or 'FATAL' in line or INPUT_FILE_PROBLEM.match(line):
            return 'SIM_ERROR', line.strip()
    for line in lines:
        if line.startswith(CONCURRENT_ASSERTION):
            return 'FAIL', line.strip()
    for line in lines:
        if TEST_BENCH_FAILURE.match(line) or 'TEST FAIL' in line:
            return 'FAIL', line.strip()
    marker = re.compile(r'TEST PASS ' + re.escape(name) + r'(?![A-Za-z0-9_])')
    passes = [index for index, line in enumerate(lines) if marker.search(line)]
    if not passes:
        return 'INCOMPLETE', f'no "TEST PASS {name}" line'
    if len(passes) > 1:
        return 'INCOMPLETE', f'"TEST PASS {name}" printed {len(passes)} times'
    if not any(END_LINE.match(line) for line in lines[passes[0] + 1:]):
        return 'INCOMPLETE', 'no $finish or $stop after the PASS line'
    return 'PASS', lines[passes[0]]


def message_counts(output):
    """Test bench Note/Info/Warning counts and the simulator WARNING lines."""
    counts = Counter()
    warnings = []
    for line in output.splitlines():
        found = TEST_BENCH_MESSAGE.match(line)
        if found:
            counts[found.group(1)] += 1
        elif line.startswith('WARNING:'):
            warnings.append(line.strip())
    return dict(counts), warnings


def log_entry(folder, name):
    return dict(file=name, sha256=sha256(folder / name))


def missing_data_files(sources, folder):
    """Data files named in quotes in the sources ("w0.mem") that are not in the run folder."""
    named = set()
    for source in sources:
        named.update(DATA_FILE.findall(Path(source).read_text(encoding='utf-8', errors='replace')))
    return sorted(name for name in named if not (folder / name).is_file())


def compile_sources(steps, folder):
    """Run the shared compile commands in order and stop at the first failure.

    steps: list of (command, log file name).  Returns (status or None, reason, records).
    """
    records = {}
    for command, log in steps:
        result = execute(command, folder, folder / log, COMPILE_S)
        records[log] = dict(wall_s=result['wall_s'], limit_s=COMPILE_S, sha256=sha256(folder / log),
                            warnings=message_counts(result['output'])[1])
        status, reason = judge_tool(result, 'COMPILE_ERROR')
        if status:
            return status, f'{Path(str(command[0])).name}: {reason}', records
    return None, '', records


def skipped(test, reason):
    return dict(status='SKIP', reason=reason, stage=None, source=test.path,
                source_sha256=sha256(ROOT / test.path),
                limit_s=dict(elab=test.elab_s, sim=test.sim_s), wall_s={}, logs={})


def run_test(name, test, folder, suffix):
    """Elaborate and simulate one test and judge it."""
    elab_log, console_log, xsim_log = name + '_elab.log', name + '_console.log', name + '_xsim.log'
    for log in (elab_log, console_log, xsim_log):
        (folder / log).unlink(missing_ok=True)
    record = dict(status=None, reason='', stage='elab', source=test.path,
                  source_sha256=sha256(ROOT / test.path),
                  limit_s=dict(elab=test.elab_s, sim=test.sim_s), wall_s={}, logs={})
    elab = execute([VIVADO_BIN / 'xelab', 'xil_defaultlib.' + name, '-s', name + suffix],
                   folder, folder / elab_log, test.elab_s)
    record['wall_s']['elab'] = elab['wall_s']
    record['logs']['elab'] = log_entry(folder, elab_log)
    record['elab_warnings'] = message_counts(elab['output'])[1]
    status, reason = judge_tool(elab, 'ELAB_ERROR')
    if status is None:
        record['stage'] = 'sim'
        sim = execute([VIVADO_BIN / 'xsim', name + suffix, '-runall', '-log', xsim_log],
                      folder, folder / console_log, test.sim_s)
        record['wall_s']['sim'] = sim['wall_s']
        record['logs']['console'] = log_entry(folder, console_log)
        # xsim writes its -log file itself; it is absent only when xsim died before opening it.
        if (folder / xsim_log).is_file():
            record['logs']['xsim'] = log_entry(folder, xsim_log)
        ends = END_TIME.findall(sim['output'])
        record['sim_end'] = ends[-1] if ends else None
        record['messages'], record['sim_warnings'] = message_counts(sim['output'])
        status, reason = judge_simulation(sim, name)
    record['status'], record['reason'] = status, reason
    return record


def run_tests(tests, selected, folder, suffix, fail_fast=False):
    """Run every selected test; every registered test gets a result.

    A test that does not pass does not stop the others unless fail_fast is set.
    """
    results = {}
    stop_reason = ''
    for name, test in tests.items():
        if name not in selected:
            results[name] = skipped(test, 'not selected')
        elif stop_reason:
            results[name] = skipped(test, stop_reason)
        else:
            results[name] = run_test(name, test, folder, suffix)
            record = results[name]
            if record['status'] == 'PASS':
                print(record['reason'], flush=True)
            else:
                log = record['logs'].get('console', record['logs'].get('elab', {})).get('file', '')
                print(f'{record["status"]} {name}: {record["reason"]} [{log}]', flush=True)
            if fail_fast and record['status'] != 'PASS':
                stop_reason = f'--fail-fast after {name}'
    return results


def skip_all(tests, reason):
    return {name: skipped(test, reason) for name, test in tests.items()}


def make_report(runner, results, before, after, setup_status, setup_reason, compile_logs, folder):
    """validation.json content: the keys of the earlier runners first, then the new ones.

    setup_status is None, or the run status when no test could run (missing data
    file: SIM_ERROR; compile failure: COMPILE_ERROR or TIMEOUT).  folder is the run
    folder; it is recorded for the reader, not checked by verify.
    """
    problems = []
    if setup_status:
        problems.append(f'{setup_status}: {setup_reason}')
    changed = sorted(name for name in before.keys() | after.keys() if before.get(name) != after.get(name))
    if changed:
        problems.append('inputs changed while the run was in progress: ' + ', '.join(changed))
    present = {record['status'] for record in results.values()}
    status = setup_status or next((s for s in RUN_ORDER if s in present), 'PASS')
    if status == 'SKIP' or (status == 'PASS' and changed):
        status = 'INCOMPLETE'
    for name, record in results.items():
        if record['status'] not in ('PASS', 'SKIP'):
            problems.append(f'{name}: {record["status"]} {record["reason"]}')
    skips = Counter(record['reason'] for record in results.values() if record['status'] == 'SKIP')
    for reason, count in skips.items():
        problems.append(f'SKIP {count}: {reason}')
    try:
        run_folder = Path(folder).relative_to(ROOT).as_posix()
    except ValueError:
        run_folder = str(folder)
    return {
        'timestamp_utc': datetime.now(timezone.utc).isoformat(),
        'tool': TOOL, 'status': status, 'note': NOTE,
        'tests': {name: r['reason'] for name, r in results.items() if r['status'] == 'PASS'},
        'source_sha256': before,
        'runner': runner,
        'run_folder': run_folder,
        'selection': 'all' if all(r['reason'] != 'not selected' for r in results.values()) else 'partial',
        'counts': {s: n for s, n in Counter(r['status'] for r in results.values()).items()},
        'setup': dict(status=setup_status or 'PASS', reason=setup_reason, compile_logs=compile_logs),
        'results': results,
        'problems': problems,
    }


def write_report(folder, report):
    """Write validation.json through a temporary name, so a partly written file never has that name."""
    path = folder / 'validation.json'
    partial = folder / 'validation.json.partial'
    partial.write_text(json.dumps(report, indent=2) + '\n', encoding='utf-8')
    os.replace(partial, path)
    return path


def finish(folder, report, label):
    """Write the report, print the summary and return the process exit code."""
    path = write_report(folder, report)
    if report['status'] == 'PASS':
        print(f'PASS: {len(report["tests"])} checks. Evidence: {path}')
        return 0
    counts = ', '.join(f'{s} {report["counts"][s]}' for s in STATUSES if s in report['counts'])
    print(f'{report["status"]}: {counts}. Evidence: {path}')
    for problem in report['problems']:
        print('  ' + problem)
    print(f'{label} failed: run status {report["status"]}', file=sys.stderr)
    return 1


def registered_tests(runner):
    """Test names the runner registers now, read from its TESTS table."""
    module = importlib.import_module(Path(runner).stem)
    return list(module.TESTS)


def verify(path):
    """Problems found when a validation.json is checked against the current tree; empty when it holds."""
    path = Path(path).resolve()
    try:
        report = json.loads(path.read_text(encoding='utf-8'))
    except (OSError, ValueError) as exc:
        return [f'cannot read {path}: {exc}']
    problems = []
    results = report.get('results')
    if not isinstance(results, dict) or not results:
        return [f'{path.name} has no per-test results (older format or partly written file)']
    if report.get('status') != 'PASS':
        problems.append(f'run status is {report.get("status")}')
    if report.get('selection') != 'all':
        problems.append('not every registered test was selected')
    try:
        registered = registered_tests(report.get('runner', ''))
    except (ImportError, AttributeError, ValueError) as exc:
        registered = []
        problems.append(f'cannot read the test list of runner {report.get("runner")}: {exc}')
    for name in registered:
        if name not in results:
            problems.append(f'{name}: no result')
    for name in results:
        if registered and name not in registered:
            problems.append(f'{name}: result for a test the runner no longer registers')
    passed = {name for name, record in results.items() if record.get('status') == 'PASS'}
    for name, record in results.items():
        if record.get('status') != 'PASS':
            problems.append(f'{name}: {record.get("status")} {record.get("reason", "")}')
    if set(report.get('tests', {})) != passed:
        problems.append('"tests" does not list exactly the passed tests')
    for relative, digest in report.get('source_sha256', {}).items():
        source = ROOT / relative
        if not source.is_file():
            problems.append(f'{relative}: missing')
        elif sha256(source) != digest:
            problems.append(f'{relative}: changed since the run')
    for name, record in results.items():
        for entry in record.get('logs', {}).values():
            log = path.parent / entry['file']
            if not log.is_file():
                problems.append(f'{name}: {entry["file"]} missing')
            elif sha256(log) != entry['sha256']:
                problems.append(f'{name}: {entry["file"]} differs from the run')
    setup = report.get('setup', {})
    for name, entry in setup.get('compile_logs', {}).items():
        log = path.parent / name
        if not log.is_file():
            problems.append(f'setup: {name} missing')
        elif sha256(log) != entry.get('sha256'):
            problems.append(f'setup: {name} differs from the run')
    # Keys the run did not write are not checked, so reports of an earlier runner still verify.
    counts = dict(Counter(record.get('status') for record in results.values()))
    if 'counts' in report and report['counts'] != counts:
        problems.append('counts does not match the per-test results')
    if setup.get('status', 'PASS') != 'PASS' and report.get('status') == 'PASS':
        problems.append(f'setup status is {setup["status"]} but the run status is PASS')
    if report.get('status') != 'PASS' and not report.get('problems'):
        problems.append('run did not pass but problems is empty')
    return problems


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('command', choices=['verify'])
    parser.add_argument('report', help='validation.json written by a runner')
    args = parser.parse_args()
    problems = verify(args.report)
    for problem in problems:
        print(problem)
    print(f'VERIFY {"FAIL" if problems else "PASS"}: {args.report}')
    return 1 if problems else 0


if __name__ == '__main__':
    sys.exit(main())
