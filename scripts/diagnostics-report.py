#!/usr/bin/env python3
"""Read a diagnostics report that a test build of Lined shared.

The report is a zip archive, or its unpacked folder, with report.json, events.jsonl and the
ink of the pages in view (see docs/diagnostics.md). Without options, this prints what the
report holds and a timeline of its events, newest last.

  --svg FILE      draws the strokes and eraser paths of the events over the page outlines,
                  numbered as in the timeline, in document points
  --points N      prints the points of the Nth stroke of the timeline as a Swift array of
                  screen points, for a test
"""

import argparse
import json
import math
from pathlib import Path
import sys
import tempfile
import zipfile


def load(path):
    """The summary and the events of a report, from its zip archive or its folder."""
    path = Path(path)
    if path.is_file():
        folder = Path(tempfile.mkdtemp(prefix='lined-diagnostics-'))
        with zipfile.ZipFile(path) as archive:
            archive.extractall(folder)
        path = folder
    report = next(path.rglob('report.json'))
    summary = json.loads(report.read_text())
    events_file = report.with_name('events.jsonl')
    events = [json.loads(line) for line in events_file.read_text().splitlines() if line.strip()]
    return summary, events, report.parent


def length(points):
    return sum(math.dist(a[:2], b[:2]) for a, b in zip(points, points[1:]))


def strokes(events):
    """The stroke events, in the order of the timeline."""
    return [event for event in events if event['kind'] == 'stroke']


def describe(event, zoom_fallback):
    details = event['details']
    kind = event['kind']
    if kind == 'stroke':
        points = details['points']
        duration = points[-1][2] if points else 0
        zoom = details.get('zoom') or zoom_fallback
        shape = f", shape {details['shape']}" if details.get('shape') else ''
        return (f"{len(points)} points, {length(points) * zoom:.0f} screen pt in {duration:.2f} s, "
                f"zoom {zoom}{shape}, id {details['id'][:8]}")
    if kind == 'scribble':
        verdict = 'scribble' if details['isScribble'] else 'no scribble'
        text = (f"{verdict}: {details['reversals']} reversals, back and forth {details['backAndForth']}, "
                f"length {details['length']}, stroke {details['stroke'][:8]}")
        for beneath in details['beneath']:
            mark = 'covered' if beneath['isCovered'] else 'left'
            crossed = '' if beneath.get('isCrossed') is None else f", crossed {beneath['isCrossed']}"
            text += f"\n{'':24}{mark} {beneath['stroke'][:8]}: part {beneath['part']}{crossed}"
        return text
    if kind == 'penHold':
        became = f"shape {details['shape']}" if details.get('shape') else 'smoothed' if details['isSmoothed'] else 'left as drawn'
        return f"{len(details['points'])} points, {details['length'] * details['zoom']:.0f} screen pt, zoom {details['zoom']}, {became}"
    if kind == 'eraser':
        return (f"{len(details['points'])} places, diameter {details['diameter']}, "
                f"strokes {details['strokesBefore']} -> {details['strokesAfter']}")
    if kind in ('undo', 'redo'):
        return ', '.join(f"page {page['page'][:8]} {page['strokesBefore']} -> {page['strokesAfter']} strokes"
                         for page in details['pages'])
    return json.dumps(details, sort_keys=True)


def timeline(summary, events):
    end = summary['exportedAt']
    zoom = (summary.get('canvas') or {}).get('zoom', 1)
    lines = []
    number = 0
    for event in events:
        label = event['kind']
        if label == 'stroke':
            number += 1
            label = f"stroke {number}"
        lines.append(f"{event['time'] - end:8.2f} s  {label:<12}{describe(event, zoom)}")
    return lines


def overview(summary, events):
    canvas = summary.get('canvas') or {}
    notebook = summary['notebook']
    lines = [
        f"Lined {summary['app']['version']} ({summary['app']['build']}) on {summary['device']['model']}, "
        f"{summary['device']['system']}",
        f"Notebook \"{notebook['title']}\", page {notebook['currentPage']} of {len(notebook['pages'])}, "
        f"pages in view {summary['pagesInView']}",
        f"Zoom {canvas.get('zoom')}, tool {(canvas.get('tools') or {}).get('tool')}, "
        f"{len(events)} events in the last {summary['window']:.0f} s",
        '',
    ]
    return lines + timeline(summary, events)


def svg(summary, events):
    """The strokes and eraser paths over the outlines of the pages they lie on."""
    paths = [(event, event['details']['points']) for event in events if event['kind'] in ('stroke', 'eraser')]
    if not paths:
        return None
    xs = [point[0] for _, points in paths for point in points]
    ys = [point[1] for _, points in paths for point in points]
    margin = 40
    left, top = min(xs) - margin, min(ys) - margin
    width, height = max(xs) - left + margin, max(ys) - top + margin
    scribbled = {event['details']['stroke'] for event in events
                 if event['kind'] == 'scribble' and event['details']['isScribble']}
    parts = [f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{left:.1f} {top:.1f} {width:.1f} {height:.1f}" '
             f'width="{min(width, 1600):.0f}" style="background:white">']
    for frame in (summary.get('canvas') or {}).get('pageFrames', []):
        parts.append(f'<rect x="{frame[0]}" y="{frame[1]}" width="{frame[2]}" height="{frame[3]}" '
                     'fill="none" stroke="#bbb" stroke-width="1"/>')
    number = 0
    for event, points in paths:
        coordinates = ' '.join(f'{point[0]},{point[1]}' for point in points)
        if event['kind'] == 'eraser':
            parts.append(f'<polyline points="{coordinates}" fill="none" stroke="#e33" stroke-opacity="0.3" '
                         f'stroke-width="{event["details"]["diameter"] / event["details"]["zoom"]}" '
                         'stroke-linecap="round" stroke-linejoin="round"/>')
            continue
        number += 1
        colour = '#16c' if event['details']['id'] in scribbled else '#111'
        parts.append(f'<polyline points="{coordinates}" fill="none" stroke="{colour}" '
                     f'stroke-width="{max(event["details"]["width"], 1)}" stroke-linecap="round" stroke-linejoin="round"/>')
        if points:
            parts.append(f'<text x="{points[0][0] + 4}" y="{points[0][1] - 4}" font-size="14" fill="#c40">{number}</text>')
    parts.append('</svg>')
    return '\n'.join(parts)


def swift_points(event):
    """The points of a stroke in screen points, from the first, as a Swift array literal."""
    details = event['details']
    zoom = details['zoom']
    points = details['points']
    origin = points[0]
    pairs = [f"({(point[0] - origin[0]) * zoom:.1f}, {(point[1] - origin[1]) * zoom:.1f})" for point in points]
    rows = [', '.join(pairs[index:index + 8]) for index in range(0, len(pairs), 8)]
    return '[\n    ' + ',\n    '.join(rows) + ',\n].map { CGPoint(x: $0.0, y: $0.1) }'


def main(arguments=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('report', help='the zip archive or its unpacked folder')
    parser.add_argument('--svg', metavar='FILE', help='write the strokes as an SVG drawing')
    parser.add_argument('--points', metavar='N', type=int, help='print the points of the Nth stroke for a test')
    options = parser.parse_args(arguments)

    summary, events, folder = load(options.report)
    if options.points is not None:
        found = strokes(events)
        if not 1 <= options.points <= len(found):
            sys.exit(f'The report has {len(found)} strokes.')
        print(swift_points(found[options.points - 1]))
        return
    print('\n'.join(overview(summary, events)))
    print(f"\nPages: {', '.join(str(path) for path in sorted((folder / 'pages').glob('*')))}")
    if options.svg:
        drawing = svg(summary, events)
        if drawing is None:
            print('No strokes to draw.')
        else:
            Path(options.svg).write_text(drawing)
            print(f'Drawing: {options.svg}')


if __name__ == '__main__':
    main()
