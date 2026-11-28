#!/usr/bin/env python3
"""Summarize ORFS results and fail when the requested stage is incomplete."""
import argparse
import json
from pathlib import Path
import re
import sys


def read_clock_period(sdc):
    period = re.search(r'^create_clock\b[^\n]*[ \t]-period[ \t]+([\d.]+)',
                       sdc.read_text(), re.MULTILINE)
    return float(period[1]) if period else None


def summarize(work, design, stage):
    logs = work / 'logs/nangate45' / design / 'base'
    reports = work / 'reports/nangate45' / design / 'base'
    results = work / 'results/nangate45' / design / 'base'
    sdc = results / '1_synth.sdc'
    clock_period_ns = read_clock_period(sdc) if sdc.is_file() else None
    timing_basis = {'synth': 'synthesis only', 'cts': 'post-CTS estimated placement parasitics',
                    'finish': 'post-route extracted parasitics'}
    result = {'design': design, 'stage': stage, 'work': str(work),
              'timing_basis': timing_basis[stage],
              'clock_period_ns': clock_period_ns, 'minimum_input_delay_ns': 0,
              'cores': 4, 'hold_repair_enabled': True}
    synth = json.loads((logs / '1_synth.json').read_text())
    result['synthesis'] = {
        'area_um2': synth['synth__design__instance__area'],
        'cell_count': synth['synth__design__instance__count'],
        'warnings': synth.get('synth__flow__warnings__count', 0),
        'errors': synth.get('synth__flow__errors__count', 0),
    }
    stat = (reports / 'synth_stat.txt').read_text()
    dffs = {}
    for line in stat.splitlines():
        match = re.match(r'\s*(\d+)\s+\S+\s+\d+\s+\S+\s+((?:DFF|SDFF|DFFE)\w*)\s*$', line)
        if match:
            dffs[match[2]] = int(match[1])
    result['mapped_storage'] = {'flip_flops': sum(dffs.values()), 'cells_by_type': dffs,
                                'synth_stat': str(reports / 'synth_stat.txt')}
    warning_lines = set()
    inferred_arrays = {}
    for path in logs.glob('1*.log'):
        for line in path.read_text(errors='replace').splitlines():
            memory = re.match(r'Memory (.+) has dimensions (\d+) x (\d+) = (\d+)(.*)$', line)
            if memory:
                inferred_arrays[memory[1]] = {
                    'name': memory[1], 'entries': int(memory[2]),
                    'bits_per_entry': int(memory[3]), 'total_bits': int(memory[4]),
                    'rom': 'ROM' in memory[5],
                }
            if re.search(r'\bwarning\b', line, re.IGNORECASE) and not re.search(r'\b0 warnings?\b', line):
                warning_lines.add(line.strip())
    result['mapped_storage']['arrays_after_coarse_synthesis'] = sorted(inferred_arrays.values(), key=lambda a: a['name'])
    result['mapped_storage']['array_bits_after_coarse_synthesis'] = sum(a['total_bits'] for a in inferred_arrays.values())
    result['synthesis_warning_messages'] = sorted(warning_lines)
    errors = []
    if result['synthesis']['errors']:
        errors.append('synthesis reported errors')
    if stage in ('cts', 'finish'):
        metrics_file = '4_1_cts.json' if stage == 'cts' else '6_report.json'
        metrics = json.loads((logs / metrics_file).read_text())
        keys = {
            'area_um2': 'design__instance__area',
            'cell_count': 'design__instance__count',
            'setup_slack_ns': 'timing__setup__ws',
            'hold_slack_ns': 'timing__hold__ws',
            'setup_tns_ns': 'timing__setup__tns',
            'hold_tns_ns': 'timing__hold__tns',
            'setup_violations': 'timing__drv__setup_violation_count',
            'hold_violations': 'timing__drv__hold_violation_count',
        }
        timing = {name: metrics[f'{stage}__{key}'] for name, key in keys.items()}
        result[stage] = timing
        for kind in ('setup', 'hold'):
            if timing[f'{kind}_slack_ns'] < 0 or timing[f'{kind}_tns_ns'] < 0 or timing[f'{kind}_violations']:
                errors.append(f'{kind} timing failed')
    if stage == 'cts':
        result['cts']['hold_buffers'] = metrics.get('cts__design__instance__count__hold_buffer', 0)
        result['cts_report'] = str(reports / '4_cts_final.rpt')
        result['backend_paths_report'] = str(reports / '4_cts_backend_paths.rpt')
    elif stage == 'finish':
        route = json.loads((logs / '5_2_route.json').read_text())
        finish_period = read_clock_period(results / '6_final.sdc')
        timing.update(
            clock_period_ns=finish_period,
            stdcell_area_um2=metrics['finish__design__instance__area__stdcell'],
            die_area_um2=metrics['finish__design__die__area'],
            route_drc_errors=route['detailedroute__route__drc_errors'],
            antenna_violations=route['detailedroute__antenna__violating__nets'],
            max_slew_violations=metrics['finish__timing__drv__max_slew'],
            max_cap_violations=metrics['finish__timing__drv__max_cap'],
        )
        for key in ('route_drc_errors', 'antenna_violations', 'max_slew_violations', 'max_cap_violations'):
            if timing[key]:
                errors.append(f'{key} is nonzero')
        spef = results / '6_final.spef'
        if not spef.is_file() or not spef.stat().st_size:
            errors.append('final extracted SPEF is missing or empty')
        if metrics['finish__flow__errors__count']:
            errors.append('finish reported errors')
        if finish_period is None or finish_period != clock_period_ns:
            errors.append('final clock period is missing or differs from synthesis')
        result['finish_report'] = str(reports / '6_finish.rpt')
    result['acceptance_errors'] = errors
    result['accepted'] = not errors
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--work', type=Path, required=True)
    parser.add_argument('--design', default='riscv_ooo')
    parser.add_argument('--stage', choices=('synth', 'cts', 'finish'), default='cts')
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()
    try:
        result = summarize(args.work, args.design, args.stage)
    except (OSError, KeyError, ValueError) as error:
        print(f'FAIL: incomplete or invalid ORFS evidence: {error}', file=sys.stderr)
        return 1
    text = json.dumps(result, indent=2) + '\n'
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(text)
    print(text, end='')
    return 0 if result['accepted'] else 1


if __name__ == '__main__':
    sys.exit(main())
