#!/usr/bin/env python3
"""Run selected Next native checks with exact toolchain, logs, and honest exit status.

The default selection is the complete macOS suite, NextCore tests, and an iOS
Simulator app/widget compile. Use --checks focused for a narrower diagnostic.
--include-full adds the complete macOS suite to an explicitly narrowed selection.
Failed commands never become passes.
"""
import argparse
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import platform
import re
import signal
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
EXPECTED_XCODE = 'Xcode 27.1\nBuild version 27A9275'
DEFAULT_CHECKS = ['macos-full', 'core', 'ios-build']
CHECKS = DEFAULT_CHECKS + ['focused']


def stamp():
    return datetime.now(timezone.utc).isoformat()


def capture(command):
    return subprocess.check_output(command, cwd=ROOT, text=True, stderr=subprocess.STDOUT).strip()


def write_json(path, value):
    temporary = path.with_suffix('.json.tmp')
    temporary.write_text(json.dumps(value, indent=2) + '\n')
    os.replace(temporary, path)


def run_logged(command, log, timeout):
    """Retain failed output and bound commands, including their process group."""
    started = time.monotonic()
    with log.open('wb') as stream:
        process = subprocess.Popen(command, cwd=ROOT, stdout=stream,
                                   stderr=subprocess.STDOUT, start_new_session=True)
        try:
            code = process.wait(timeout=timeout)
            timed_out = False
        except (subprocess.TimeoutExpired, KeyboardInterrupt) as error:
            os.killpg(process.pid, signal.SIGTERM)
            try:
                process.wait(timeout=10)
            except subprocess.TimeoutExpired:
                os.killpg(process.pid, signal.SIGKILL)
                process.wait()
            if isinstance(error, KeyboardInterrupt):
                raise
            code, timed_out = 124, True
    return {'command': command, 'exit_code': code, 'timed_out': timed_out,
            'duration_seconds': round(time.monotonic() - started, 3), 'log': str(log)}


def command_for(name, output):
    artifacts = output / 'artifacts'
    if name == 'core':
        return ['swift', 'test', '--package-path', str(ROOT / 'Next/NextCore'),
                '--scratch-path', str(output / 'build/core')], None
    destination = 'generic/platform=iOS Simulator' if name == 'ios-build' else 'platform=macOS'
    result = artifacts / (name + '.xcresult')
    command = ['xcodebuild', '-project', str(ROOT / 'Next/Next.xcodeproj'), '-scheme', 'Next',
               '-configuration', 'Debug', '-destination', destination,
               '-derivedDataPath', str(output / ('build/ios' if name == 'ios-build' else 'build/macos')),
               '-resultBundlePath', str(result), 'CODE_SIGNING_ALLOWED=NO']
    if name != 'ios-build':
        command += ['-parallel-testing-enabled', 'NO']
    if name == 'focused':
        command += ['-only-testing:NextTests/AppRuntimeEnvironmentTests',
                    '-only-testing:NextTests/MigrationBaselineTests']
    command += ['build' if name == 'ios-build' else 'test']
    return command, result


def execute_check(name, output, timeout, mac_focus_source_sha=None, exclude_owned_window_tests=False, selected_macos_tests=None, macos_derived_data=None):
    command, bundle = command_for(name, output)
    if selected_macos_tests:
        if name != 'macos-full' or any(not re.fullmatch(r'[A-Za-z_][A-Za-z0-9_]*/test[A-Za-z0-9_]+', value) for value in selected_macos_tests):
            raise ValueError('Focused Mac selection requires macos-full and class/testMethod names')
        command[-1:-1] = ['-only-testing:NextTests/' + value for value in selected_macos_tests]
    if macos_derived_data is not None:
        if name != 'macos-full': raise ValueError('Mac cache override requires macos-full')
        command[command.index('-derivedDataPath') + 1] = str(macos_derived_data)
    excluded_tests = []
    if exclude_owned_window_tests:
        if name != 'macos-full' or mac_focus_source_sha is not None:
            raise ValueError('Owned-window exclusion is only available for macos-full without interactive focus')
        test_source = (ROOT / 'Next/NextTests/RepositoryTaskWindowTests.swift').read_text()
        excluded_tests = ['NextTests/RepositoryTaskWindowTests/' + value
                          for value in re.findall(r'^    func (test[A-Za-z0-9_]+)\(', test_source, re.MULTILINE)]
        if len(excluded_tests) < 5:
            raise ValueError('Review the explicit owned-window exclusion list; expected at least five cases')
        command[-1:-1] = ['-skip-testing:NextTests/RepositoryTaskWindowTests']
    if mac_focus_source_sha is not None:
        if name != 'macos-full' or not re.fullmatch(r'[a-f0-9]{40}', mac_focus_source_sha):
            raise ValueError('Interactive focus requires macos-full and an exact source SHA')
        command[-1:-1] = ['NEXT_V2_MAC_INTERACTIVE_FOCUS=1', 'NEXT_V2_MAC_TEST_SOURCE_SHA=' + mac_focus_source_sha]
    artifacts = output / 'artifacts'
    result = run_logged(command, artifacts / (name + '.log'), timeout)
    result['name'] = name
    if selected_macos_tests:
        result['selected_tests'] = ['NextTests/' + value for value in selected_macos_tests]
        result['full_mac_gate_satisfied'] = False
        result['scope'] = 'Focused Mac regression cases only; not a complete Mac suite'
    if excluded_tests:
        result['excluded_tests'] = excluded_tests
        result['excluded_test_count'] = len(excluded_tests)
        result['full_mac_gate_satisfied'] = False
        result['scope'] = 'Mac regression excluding foreground-dependent owned-window cases; not a complete Mac suite'
    if bundle is not None:
        result['xcresult'] = str(bundle)
        if bundle.exists():
            kind = 'build-results' if name == 'ios-build' else 'test-results'
            summary_command = ['xcrun', 'xcresulttool', 'get', kind]
            if kind == 'test-results':
                summary_command += ['summary']
            summary_command += ['--path', str(bundle)]
            try:
                extracted = subprocess.run(summary_command, cwd=ROOT, text=True,
                                           stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=60)
            except (OSError, subprocess.SubprocessError) as error:
                extracted = None
                (artifacts / (name + '-summary-error.log')).write_text(str(error))
                result['verification_error'] = 'xcresult extraction failed; command output is retained'
            if extracted is not None and extracted.returncode == 0:
                summary = json.loads(extracted.stdout)
                summary_path = artifacts / (name + '-summary.json')
                write_json(summary_path, summary)
                result['summary'] = str(summary_path)
                if name != 'ios-build' and result['exit_code'] == 0:
                    if summary.get('passedTests', 0) == 0 or summary.get('failedTests', 0) != 0:
                        result['verification_error'] = 'No passing native tests or unexpected failures in xcresult'
            elif extracted is not None:
                (artifacts / (name + '-summary-error.log')).write_text(extracted.stderr)
                result['verification_error'] = 'xcresult summary unavailable; inspect raw command output'
        elif result['exit_code'] == 0:
            result['verification_error'] = 'Successful native command produced no xcresult'
    elif result['exit_code'] == 0:
        text = Path(result['log']).read_text(errors='replace')
        matches = re.findall(r'Test run with (\d+) tests? (?:in .*? )?passed', text)
        if not matches or int(matches[-1]) == 0:
            result['verification_error'] = 'No nonempty Swift Testing success found in NextCore output'
    result['passed'] = result['exit_code'] == 0 and not result.get('verification_error')
    return result


def overall_exit(results):
    return 0 if results and all(result['passed'] for result in results) else 1


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output-dir', type=Path, help='New directory outside the checkout; default is a unique temp directory')
    parser.add_argument('--checks', nargs='+', choices=CHECKS, default=DEFAULT_CHECKS)
    parser.add_argument('--include-full', action='store_true', help='Also run the complete macOS suite; failures retain nonzero status')
    parser.add_argument('--timeout-seconds', type=int, default=1200, help='Maximum time per check (default 20 minutes)')
    args = parser.parse_args()
    if platform.system() != 'Darwin':
        parser.error('Native checks require macOS with the documented Xcode toolchain')
    if args.timeout_seconds < 1:
        parser.error('--timeout-seconds must be positive')
    if args.output_dir:
        output = args.output_dir.expanduser().resolve()
        if output == ROOT or ROOT in output.parents:
            parser.error('--output-dir must be outside the source checkout')
        output.mkdir(parents=True, exist_ok=False)
    else:
        output = Path(tempfile.mkdtemp(prefix='next-v2-native-checks-')).resolve()
    (output / 'artifacts').mkdir()
    report_path = output / 'artifacts/report.json'
    selected = list(dict.fromkeys(args.checks + (['macos-full'] if args.include_full else [])))
    report = {'started': stamp(), 'selected_checks': selected, 'results': [],
              'scope': 'Selected checks only. iOS tests and backend/contract CI are not provided by this runner.'}
    write_json(report_path, report)
    print('Artifacts: ' + str(report_path.parent), flush=True)
    try:
        report['source_sha'] = capture(['git', '-c', 'core.fsmonitor=false', 'rev-parse', 'HEAD'])
        dirty = capture(['git', '-c', 'core.fsmonitor=false', 'status', '--porcelain'])
        if dirty:
            raise ValueError('Checkout must be clean so the recorded SHA identifies tested source')
        report['xcode'] = capture(['xcodebuild', '-version'])
        if report['xcode'] != EXPECTED_XCODE:
            raise ValueError('Expected ' + EXPECTED_XCODE.replace('\n', ', ') + '; select that Xcode with DEVELOPER_DIR')
        report['macos'] = capture(['sw_vers'])
        report['swift'] = capture(['swift', '--version'])
        report['python'] = sys.version.split()[0]
        for name in selected:
            print('Running ' + name, flush=True)
            report['results'].append(execute_check(name, output, args.timeout_seconds))
            write_json(report_path, report)
        if (capture(['git', '-c', 'core.fsmonitor=false', 'rev-parse', 'HEAD']) != report['source_sha']
                or capture(['git', '-c', 'core.fsmonitor=false', 'status', '--porcelain'])):
            raise ValueError('Source changed during native checks; the recorded SHA no longer identifies all tested inputs')
        report['exit_code'] = overall_exit(report['results'])
    except (ValueError, OSError, subprocess.SubprocessError, KeyboardInterrupt) as error:
        report['error'] = str(error) or 'Interrupted'
        report['exit_code'] = 2
    report['completed'] = stamp()
    write_json(report_path, report)
    for result in report['results']:
        print(result['name'] + ': ' + ('passed' if result['passed'] else 'FAILED') +
              ' (command exit ' + str(result['exit_code']) + ')')
    return report['exit_code']


if __name__ == '__main__':
    sys.exit(main())
