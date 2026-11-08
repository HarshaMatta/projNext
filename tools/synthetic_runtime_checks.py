#!/usr/bin/env python3
"""NX-020/NX-021 synthetic-only runtime proof. All native commands run serially.

Requires a clean committed checkout, Xcode 27.1 (27A9275), and iOS 26.5.
Creates and deletes its own unique simulator; never uses an existing device.
Artifacts stay outside the checkout. Any failed/empty test run remains nonzero.
"""
import argparse
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import platform
import re
import subprocess
import sys
import tempfile
import uuid

sys.dont_write_bytecode = True

from native_checks import EXPECTED_XCODE, capture, execute_check, run_logged, write_json

ROOT = Path(__file__).resolve().parents[1]
CHECKS = ['storage', 'core', 'macos-full', 'ios-build', 'ios-test-build', 'ios-hosted', 'ios-ui', 'macos-hosted']
RUNTIME = 'com.apple.CoreSimulator.SimRuntime.iOS-26-5'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output-dir', type=Path)
    parser.add_argument('--ios-derived-data', type=Path, help='Optional task-owned cache outside checkout; serialize all uses')
    parser.add_argument('--macos-derived-data', type=Path, help='Optional serialized Mac cache outside checkout')
    parser.add_argument('--macos-exclude-owned-window-tests', action='store_true', help='Explicitly exclude only RepositoryTaskWindowTests from macos-full; retain excluded IDs and incomplete Mac gate')
    parser.add_argument('--macos-interactive-focus', action='store_true', help='Opt-in bounded manual activation of a verified test-owned Mac window; record handshake')
    parser.add_argument('--macos-test', action='append', default=[], help='Optional Mac hosted/full class/testMethod selection, retained in report')
    parser.add_argument('--ios-content-size', choices=['accessibility-extra-large'], help='Set/query only the runner-owned disposable simulator through official simctl ui; default unchanged')
    parser.add_argument('--ui-test', action='append', default=[], help='Optional UI class/testMethod selection, retained in report')
    parser.add_argument('--storage-scratch-path', type=Path, help='Optional task-owned storage cache outside checkout; serialize all uses')
    parser.add_argument('--checks', nargs='+', choices=CHECKS, default=CHECKS)
    parser.add_argument('--timeout-seconds', type=int, default=1200)
    args = parser.parse_args()
    if args.macos_test and (sum(value in args.checks for value in ['macos-hosted', 'macos-full']) != 1 or any(not re.fullmatch(r'[A-Za-z_][A-Za-z0-9_]*/test[A-Za-z0-9_]+', value) for value in args.macos_test)):
        parser.error('--macos-test requires exactly one Mac hosted/full check and class/testMethod names')
    if args.ui_test and ('ios-ui' not in args.checks or any(not re.fullmatch(r'[A-Za-z_][A-Za-z0-9_]*/test[A-Za-z0-9_]+', value) for value in args.ui_test)):
        parser.error('--ui-test requires ios-ui and class/testMethod names')
    if args.macos_interactive_focus and not any(value in args.checks for value in ['macos-hosted', 'macos-full']):
        parser.error('--macos-interactive-focus requires a Mac hosted/full check')
    if args.macos_exclude_owned_window_tests and ('macos-full' not in args.checks or 'macos-hosted' in args.checks or args.macos_interactive_focus):
        parser.error('--macos-exclude-owned-window-tests requires macos-full without interactive focus')
    if args.ios_content_size and 'ios-ui' not in args.checks:
        parser.error('--ios-content-size requires a disposable ios-ui check')
    if platform.system() != 'Darwin' or args.timeout_seconds < 1:
        parser.error('Requires macOS and a positive timeout')
    output = args.output_dir.expanduser().resolve() if args.output_dir else Path(tempfile.mkdtemp(prefix='next-nx020-runtime-'))
    if output == ROOT or ROOT in output.parents:
        parser.error('Artifacts must be outside the checkout')
    if args.output_dir:
        output.mkdir(parents=True, exist_ok=False)
    ios_derived_data = args.ios_derived_data.expanduser().resolve() if args.ios_derived_data else output / 'build/ios'
    if ios_derived_data == ROOT or ROOT in ios_derived_data.parents:
        parser.error('Derived data must be outside the checkout')
    storage_scratch_path = args.storage_scratch_path.expanduser().resolve() if args.storage_scratch_path else output / 'build/storage'
    if storage_scratch_path == ROOT or ROOT in storage_scratch_path.parents:
        parser.error('Storage scratch path must be outside the checkout')
    macos_derived_data = args.macos_derived_data.expanduser().resolve() if args.macos_derived_data else output / 'build/macos'
    if macos_derived_data == ROOT or ROOT in macos_derived_data.parents:
        parser.error('Mac derived data must be outside checkout')
    artifacts = output / 'artifacts'; artifacts.mkdir()
    report_path = artifacts / 'report.json'
    report = {'started': datetime.now(timezone.utc).isoformat(), 'selected_checks': args.checks,
              'results': [], 'ios_content_size_requested': args.ios_content_size, 'macos_exclude_owned_window_tests': args.macos_exclude_owned_window_tests, 'macos_interactive_focus': args.macos_interactive_focus, 'ui_tests': args.ui_test, 'macos_tests': args.macos_test, 'macos_derived_data': str(macos_derived_data), 'ios_derived_data': str(ios_derived_data), 'scope': 'Debug disposable synthetic repository and bundled-fixture-only legacy import; no personal vault, network sync or production cutover.', 'storage_scratch_path': str(storage_scratch_path)}
    device = None
    def recorded(command, name, timeout=None):
        result = run_logged(command, artifacts / (name + '.log'), timeout or args.timeout_seconds)
        result['name'] = name; result['passed'] = result['exit_code'] == 0
        return result
    def save(): write_json(report_path, report)
    print('Artifacts: ' + str(artifacts), flush=True)
    try:
        report['source_sha'] = capture(['git', '-c', 'core.fsmonitor=false', 'rev-parse', 'HEAD'])
        if capture(['git', '-c', 'core.fsmonitor=false', 'status', '--porcelain']):
            raise ValueError('Commit source before testing: checkout must be clean')
        report['xcode'] = capture(['xcodebuild', '-version'])
        report['swift'] = capture(['swift', '--version']); report['macos'] = capture(['sw_vers'])
        if report['xcode'] != EXPECTED_XCODE: raise ValueError('Unexpected Xcode: ' + report['xcode'])
        if any(check in ['ios-hosted', 'ios-ui'] for check in args.checks):
            runtimes = json.loads(capture(['xcrun', 'simctl', 'list', 'runtimes', '-j']))
            runtime = next((r for r in runtimes['runtimes'] if r['identifier'] == RUNTIME and r['isAvailable']), None)
            if not runtime: raise ValueError('iOS 26.5 runtime unavailable; runtime verification not performed')
            report['runtime'] = {key: runtime[key] for key in ['name', 'version', 'buildversion', 'identifier']}
            types = json.loads(capture(['xcrun', 'simctl', 'list', 'devicetypes', '-j']))['devicetypes']
            kind = next(t for t in types if t['name'] == 'iPhone 17 Pro')
            name = 'Next-NX020-' + str(uuid.uuid4())
            device = capture(['xcrun', 'simctl', 'create', name, kind['identifier'], RUNTIME])
            report['device'] = {'udid': device, 'name': name, 'type': kind['identifier'], 'disposable': True}
            for action in [['xcrun', 'simctl', 'boot', device], ['xcrun', 'simctl', 'bootstatus', device, '-b']]:
                result = recorded(action, 'simulator-' + action[2]); report['results'].append(result); save()
                if not result['passed']: raise ValueError('Disposable simulator did not boot')
            if args.ios_content_size:
                setting = recorded(['xcrun', 'simctl', 'ui', device, 'content_size', args.ios_content_size], 'simulator-content-size-set')
                report['results'].append(setting); save()
                if not setting['passed']: raise ValueError('Owned simulator content_size setup failed')
                observed = recorded(['xcrun', 'simctl', 'ui', device, 'content_size'], 'simulator-content-size-query')
                report['results'].append(observed)
                report['simulator_ui_content_size'] = Path(observed['log']).read_text().strip()
                save()
                if not observed['passed'] or report['simulator_ui_content_size'] != args.ios_content_size:
                    raise ValueError('Owned simulator content_size query did not confirm requested category')
        save()
        for check in args.checks:
            report['active_check'] = check; save()
            print('Running ' + check, flush=True)
            if check in ['core', 'macos-full', 'ios-build']:
                result = execute_check(check, output, args.timeout_seconds,
                    mac_focus_source_sha=report['source_sha'] if check == 'macos-full' and args.macos_interactive_focus else None,
                    exclude_owned_window_tests=check == 'macos-full' and args.macos_exclude_owned_window_tests,
                    selected_macos_tests=args.macos_test if check == 'macos-full' else None,
                    macos_derived_data=macos_derived_data if check == 'macos-full' else None)
            elif check == 'ios-test-build':
                bundle = artifacts / (check + '.xcresult')
                command = ['xcodebuild', '-project', str(ROOT / 'Next/Next.xcodeproj'), '-scheme', 'NextRepository',
                           '-configuration', 'Debug', '-destination', 'generic/platform=iOS Simulator',
                           '-derivedDataPath', str(ios_derived_data), '-resultBundlePath', str(bundle),
                           'CODE_SIGNING_ALLOWED=NO', 'build-for-testing']
                result = recorded(command, check); result['xcresult'] = str(bundle)
                result['passed'] = result['passed'] and bundle.exists()
            elif check == 'storage':
                result = recorded(['swift', 'test', '--package-path', str(ROOT / 'Next/NextStorage'),
                                   '--scratch-path', str(storage_scratch_path)], check)
                matches = re.findall(r'Test run with (\d+) tests? (?:in .*? )?passed', Path(result['log']).read_text(errors='replace'))
                result['passed_tests'] = int(matches[-1]) if matches else 0
                result['passed'] = result['passed'] and result['passed_tests'] > 0
            else:
                bundle = artifacts / (check + '.xcresult')
                target = 'NextTests/RepositoryTaskWindowTests' if check == 'macos-hosted' else ('NextRepositoryTests' if check == 'ios-hosted' else 'NextRepositoryUITests')
                scheme = 'Next' if check == 'macos-hosted' else 'NextRepository'
                destination = 'platform=macOS' if check == 'macos-hosted' else 'platform=iOS Simulator,id=' + device
                derived_data = macos_derived_data if check == 'macos-hosted' else ios_derived_data
                command = ['xcodebuild', '-project', str(ROOT / 'Next/Next.xcodeproj'), '-scheme', scheme,
                           '-configuration', 'Debug', '-destination', destination,
                           '-derivedDataPath', str(derived_data), '-resultBundlePath', str(bundle),
                           '-parallel-testing-enabled', 'NO', '-maximum-concurrent-test-simulator-destinations', '1',
                           '-only-testing:' + target, 'CODE_SIGNING_ALLOWED=NO', 'test']
                if check == 'macos-hosted' and args.macos_interactive_focus:
                    command[-1:-1] = ['NEXT_V2_MAC_INTERACTIVE_FOCUS=1', 'NEXT_V2_MAC_TEST_SOURCE_SHA=' + report['source_sha']]
                if check == 'macos-hosted' and args.macos_test:
                    command = [arg for arg in command if not arg.startswith('-only-testing:')]
                    command[-1:-1] = ['-only-testing:NextTests/' + value for value in args.macos_test]
                if check == 'ios-ui' and args.ui_test:
                    command = [arg for arg in command if not arg.startswith('-only-testing:')]
                    command[-1:-1] = ['-only-testing:NextRepositoryUITests/' + value for value in args.ui_test]
                result = recorded(command, check); result['xcresult'] = str(bundle)
                if bundle.exists():
                    extraction = recorded(['xcrun', 'xcresulttool', 'get', 'test-results', 'summary', '--path', str(bundle)], check + '-summary')
                    if extraction['passed']:
                        summary = json.loads(Path(extraction['log']).read_text())
                        write_json(artifacts / (check + '-summary.json'), summary)
                        result['passed_tests'] = summary.get('passedTests', 0)
                        result['passed'] = result['passed'] and result['passed_tests'] > 0 and summary.get('failedTests', 0) == 0
                    else:
                        result['passed'] = False; result['verification_error'] = 'Missing test summary'
                    if check in ['ios-ui', 'macos-hosted']:
                        attachments = artifacts / (check + '-screenshots')
                        export = recorded(['xcrun', 'xcresulttool', 'export', 'attachments', '--path', str(bundle),
                                           '--output-path', str(attachments)], 'ios-ui-attachments')
                        result['attachments_export'] = export
                        images = [str(p) for p in attachments.rglob('*') if p.suffix.lower() in ['.png', '.jpg', '.jpeg'] and p.stat().st_size > 0]
                        result['screenshots'] = images
                        if not export['passed'] or not images:
                            result['passed'] = False; result['verification_error'] = 'No exported UI screenshots'
                else:
                    result['passed'] = False; result['verification_error'] = 'No xcresult bundle'
            report['results'].append(result); report.pop('active_check', None); save()
            print(check + ': ' + ('passed' if result['passed'] else 'FAILED'), flush=True)
        if capture(['git', '-c', 'core.fsmonitor=false', 'rev-parse', 'HEAD']) != report['source_sha'] or capture(['git', '-c', 'core.fsmonitor=false', 'status', '--porcelain']):
            raise ValueError('Source changed while testing; results no longer identify one clean commit')
        report['exit_code'] = 0 if report['results'] and all(r['passed'] for r in report['results']) else 1
    except (ValueError, OSError, subprocess.SubprocessError, StopIteration, KeyboardInterrupt) as error:
        report['error'] = str(error) or type(error).__name__; report['exit_code'] = 2
    finally:
        if device:
            cleanup = []
            for action in ['shutdown', 'delete']:
                cleanup.append(recorded(['xcrun', 'simctl', action, device], 'simulator-' + action, 60))
            report['cleanup'] = cleanup
            if not all(r['passed'] for r in cleanup): report['exit_code'] = report.get('exit_code', 1) or 1
        report['completed'] = datetime.now(timezone.utc).isoformat(); save()
    return report['exit_code']


if __name__ == '__main__':
    sys.exit(main())
