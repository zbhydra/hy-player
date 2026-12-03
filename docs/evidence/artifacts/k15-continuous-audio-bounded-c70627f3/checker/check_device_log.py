import argparse
from datetime import datetime
from hashlib import sha256
import json
from pathlib import Path
import re


ACCESS_UNITS = 1_126
PCM_FRAMES = 1_153_024
RING_FRAMES = 12_000
HILOG = re.compile(
    r'^\s*(?:\d{4}-)?\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d+\s+'
    r'(\d+)\s+\d+\s+[VDIWEF]\s+A00000/K15Continuity:\s+run=(\d+) stage=([a-z_]+)(?:\s+(.*))?$'
)
FIELD = re.compile(r'\b([a-z_]+)=(.*?)(?=\s+[a-z_]+=|$)')
BOUNDS = re.compile(r'^\[(\d+),(\d+)\]\[(\d+),(\d+)\]$')


def require(condition, message):
    if not condition:
        raise ValueError(message)


def parse(text):
    trials = {}
    for line in text.splitlines():
        record = HILOG.fullmatch(line)
        if record:
            pid, run, stage, body = record.groups()
            fields = dict(FIELD.findall(body or ''))
            trials.setdefault((int(pid), int(run)), []).append((stage, fields))
    return trials


def matching(events, name):
    return [fields for stage, fields in events if stage == name]


def single(events, name):
    found = matching(events, name)
    require(len(found) == 1, f'Expected one {name} event in this trial, found {len(found)}.')
    return found[0]


def select_trial(trials, mode, pid=None, run=None):
    scoped = {key: events for key, events in trials.items()
              if (pid is None or pid == key[0]) and (run is None or run == key[1])}
    options = [key for key, events in scoped.items()
               if any(fields.get('mode') == mode for fields in matching(events, 'evidence'))]
    if len(options) == 1:
        key = options[0]
        return key, scoped[key]
    if not options and pid is not None and run is not None and (pid, run) in scoped:
        return (pid, run), scoped[(pid, run)]
    choices = options or list(scoped) or list(trials)
    selectors = ', '.join(f'--pid {value[0]} --run {value[1]}' for value in sorted(choices))
    if options:
        raise ValueError(f'Multiple {mode} trials match. Select one using {selectors}.')
    raise ValueError(f'No {mode} trial matched.' + (f' Observed {selectors}.' if selectors else ''))


def numbers(fields, *names):
    return [int(fields[name]) for name in names]


def verify_clock(summary, points):
    frame, stamp, queued = numbers(summary, 'renderer_frame', 'stamp_ns', 'peak_queued_frames')
    require(frame > 0 and stamp > 0, 'The trial needs a positive presented frame and renderer timestamp.')
    require(0 < queued <= RING_FRAMES, f'The trial reported an invalid PCM queue peak of {queued} frames.')
    observed = [tuple(numbers(fields, 'frame', 'stamp_ns')) for fields in points]
    require(observed and all(position >= 0 and time > 0 for position, time in observed),
            'Presentation events need nonnegative frames and positive raw timestamps.')
    require(all(new[0] >= old[0] and new[1] >= old[1] for old, new in zip(observed, observed[1:])),
            'Presentation events must advance in clock order.')
    require(frame >= observed[-1][0] and stamp >= observed[-1][1],
            'The terminal renderer position precedes a logged presentation sample.')
    return frame, stamp, observed


def verify_drain(summary, points, observed, frame):
    packets, before_start, decoded, delivered, tail, advances = numbers(summary, 'input_packets', 'packets_before_start',
        'decoded_frames', 'delivered_frames', 'last_media_frame', 'clock_advances')
    require((packets, decoded, delivered) == (ACCESS_UNITS, PCM_FRAMES, PCM_FRAMES),
            f'The ADTS fixture requires {ACCESS_UNITS} access units and {PCM_FRAMES} decoded and delivered frames. '
            f'Observed {packets}, {decoded}, and {delivered}.')
    end = (frame, int(summary['stamp_ns']))
    timeline = [*observed, end]
    clock_advanced = any(new[0] > old[0] and new[1] > old[1] for old, new in zip(timeline, timeline[1:]))
    require(0 < before_start < packets and advances > 1 and clock_advanced and any(position > 0 for position, _ in observed),
            'Drain needs a positive presentation sample and renderer progress after startup.')
    require(frame >= tail >= delivered, 'The renderer has not presented the actual media tail.')
    require(numbers(summary, 'input_eos', 'output_eos', 'finish') == [1, 1, 1],
            'Drain needs both SDK EOS events and a drained finish.')
    if tail > delivered:
        require(summary['interior_gap'] == '1' and int(summary['media_clock_unavailable_reads']) > 0 and
                points[-1]['media_valid'] == '0', 'The media clock must be unavailable after the recorded interior gap.')


def verify_stop(summary, events, frame, stamp):
    wait = single(events, 'stop_wait')
    request = single(events, 'user_stop')
    end = single(events, 'stop_wait_return')
    begin, wait_frame = numbers(wait, 'begin_ns', 'frame')
    stop_ns = int(request['at_ns'])
    resume_ns = int(end['end_ns'])
    stopped = int(single(events, 'renderer_stop')['at_ns'])
    released = int(single(events, 'renderer_release')['at_ns'])
    require(wait_frame == frame and frame > 0 and stamp <= begin,
            'Stop needs the positive presented frame and timestamp observed at the wait.')
    require(request['waiting'] == '1' and end['signalled'] == '1' and summary['finish'] == '2',
            'The native Stop event must have woken the active wait.')
    require(0 < begin <= stop_ns <= resume_ns <= stopped <= released and stop_ns == int(summary['stop_ns']),
            'The Stop request, wait return and renderer retirement must match the same monotonic timeline.')
    require(summary['output_eos'] == '0', 'An EOS run does not qualify as Stop during the wait.')
    return stop_ns


def verify_native(mode, events):
    summary = single(events, 'evidence')
    require(summary['mode'] == mode and summary['outcome'] == ('1' if mode == 'drain' else '2'),
            f"Probe reported {summary['mode']} outcome={summary['outcome']}.")
    status = single(events, 'continuous_result')
    require(status['error'] == 'ok', f"The continuous session reported {status['error']} "
            f"from {status.get('operation') or 'the SDK'} with code {status.get('native', 'unknown')}.")
    packets = matching(events, 'first_packet')
    adts = [packet for packet in packets if packet.get('fixture') == 'adts']
    require(len(adts) == 1, f'Expected one ADTS framing observation, found {len(adts)}.')
    packet = adts[0]
    require(packet['framing'] == 'adts' and numbers(packet, 'is_adts', 'rate', 'channels', 'adts_frames') ==
            [1, 48_000, 1, 1], 'The SDK source must expose the packaged 48 kHz mono ADTS track.')
    for event in ('renderer_start', 'renderer_stop', 'renderer_release'):
        code = single(events, event)['code']
        require(code == '0', f'The SDK reported {event} code {code}.')
    require(single(events, 'renderer_release')['attempt'] == '1' and
            summary['retired'] == '1' and summary['retirement_pending'] == '0',
            'The renderer must retire on its only release attempt.')
    points = matching(events, 'presentation')
    frame, stamp, observed = verify_clock(summary, points)
    report = {'probe': summary, 'firstAdtsPacket': packet,
              'mp4TrackObservation': [packet for packet in packets if packet.get('fixture') == 'mp4']}
    if mode == 'drain':
        verify_drain(summary, points, observed, frame)
    else:
        report['nativeStopRequestNs'] = verify_stop(summary, events, frame, stamp)
    return report


def recorded_time(record, name):
    stamp = datetime.fromisoformat(record[name])
    require(stamp.utcoffset() is not None, f'The UI receipt needs an offset in {name}.')
    return stamp


def verify_ui_receipt(receipt, trial, stop_ns, log_sha):
    require((receipt['pid'], receipt['run'], receipt['stopRequestNs'], receipt['logSha256']) ==
            (*trial, stop_ns, log_sha), 'The UI receipt must match the log SHA-256, PID, run and Stop timestamp.')
    before, click, after = (receipt[field] for field in ('before', 'click', 'after'))
    require(before['status'] == 'Choose Stop playback' and before['buttonId'] == 'stop-playback' and
            (before['buttonEnabled'] == 'true' or before['buttonEnabled'] is True),
            'The UI receipt needs the ready state and enabled Stop button.')
    require(click['label'] == 'Stop playback' and click['ack'] == 'No Error',
            'The UI receipt needs the successful UITest Stop playback click.')
    box = BOUNDS.fullmatch(before['buttonBounds'])
    point = click['point']
    require(box is not None and isinstance(point, list) and len(point) == 2 and all(type(axis) is int for axis in point),
            'The UI receipt needs the observed button bounds and click coordinates.')
    left, top, right, bottom = map(int, box.groups())
    require(left <= point[0] < right and top <= point[1] < bottom, 'The UITest click is outside the recorded Stop button.')
    require(after['status'] == 'Audio stopped and released' and recorded_time(before, 'observedAtHost') <=
            recorded_time(click, 'hostAt') <= recorded_time(after, 'observedAtHost'),
            'The UI receipt must record the ready layout, click and stopped layout in that order.')
    return {'button': before['buttonId'], 'point': point, 'ack': click['ack'], 'observedAtHost': after['observedAtHost']}


def main():
    parser = argparse.ArgumentParser(description='Verify one raw HiLog trial from K15Continuity.')
    parser.add_argument('mode', choices=('drain', 'stop_wait'))
    parser.add_argument('log', type=Path)
    parser.add_argument('--pid', type=int, help='Process ID from the HiLog prefix')
    parser.add_argument('--run', type=int, help='Run number logged by the probe')
    parser.add_argument('--ui-receipt', type=Path, help='Recorded UITest and UI observations for stop_wait')
    args = parser.parse_args()
    try:
        raw = args.log.read_bytes()
        trial, events = select_trial(parse(raw.decode('utf-8-sig', errors='replace')), args.mode, args.pid, args.run)
        report = verify_native(args.mode, events)
        result = {'pid': trial[0], 'run': trial[1], 'logSha256': sha256(raw).hexdigest(), **report}
        if args.mode == 'stop_wait':
            stop_ns = report['nativeStopRequestNs']
            require(args.ui_receipt is not None, f'Native Stop was observed for PID {trial[0]}, run {trial[1]} at {stop_ns} ns. '
                    'Supply --ui-receipt to verify the UI click.')
            receipt = json.loads(args.ui_receipt.read_text(encoding='utf-8-sig'))
            result['uiStop'] = verify_ui_receipt(receipt, trial, stop_ns, result['logSha256'])
        else:
            require(args.ui_receipt is None, '--ui-receipt belongs to a stop_wait trial.')
    except KeyError as error:
        parser.error(f'Missing evidence field {error.args[0]}.')
    except (ValueError, TypeError, OSError) as error:
        parser.error(str(error))
    print(json.dumps(result, indent=2))


if __name__ == '__main__':
    main()
