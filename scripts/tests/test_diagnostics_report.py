import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
import zipfile


SCRIPT = Path(__file__).resolve().parents[1] / 'diagnostics-report.py'
SPEC = importlib.util.spec_from_file_location('diagnostics_report', SCRIPT)
report = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(report)

SUMMARY = {
    'exportedAt': 100.0,
    'window': 60,
    'app': {'version': '0.1.0', 'build': '30'},
    'device': {'model': 'iPad16,6', 'system': 'iPadOS 27.2'},
    'notebook': {'title': 'Notes', 'currentPage': 1, 'pages': [{}]},
    'canvas': {'zoom': 2, 'pageFrames': [[20, 20, 1190, 1684]], 'tools': {'tool': 'pen'}},
    'pagesInView': [1],
}
STROKE = {'time': 98.0, 'kind': 'stroke', 'details': {
    'id': 'ABCDEF12-0000', 'zoom': 2, 'width': 1.4, 'color': '#111114FF', 'shape': None,
    'points': [[100, 100, 0, 0.5, 1, 1], [100, 130, 0.1, 0.5, 1, 1], [104, 100, 0.2, 0.5, 1, 1]],
}}
SCRIBBLE = {'time': 98.0, 'kind': 'scribble', 'details': {
    'stroke': 'ABCDEF12-0000', 'stretch': 5, 'length': 60, 'backAndForth': 0.9, 'reversals': 2, 'isScribble': True,
    'beneath': [{'stroke': '12345678-0000', 'part': 0.3, 'isCrossed': True, 'isCovered': True}],
}}


def archive(folder):
    contents = folder / 'Lined Diagnostics'
    (contents / 'pages').mkdir(parents=True)
    (contents / 'report.json').write_text(json.dumps(SUMMARY))
    (contents / 'events.jsonl').write_text(json.dumps(STROKE) + '\n' + json.dumps(SCRIBBLE) + '\n')
    path = folder / 'report.zip'
    with zipfile.ZipFile(path, 'w') as zipped:
        for file in contents.rglob('*'):
            zipped.write(file, file.relative_to(folder))
    return path


class ReportTests(unittest.TestCase):
    def test_reads_a_zip_archive(self):
        with tempfile.TemporaryDirectory() as folder:
            summary, events, _ = report.load(archive(Path(folder)))
        self.assertEqual(summary['app']['build'], '30')
        self.assertEqual([event['kind'] for event in events], ['stroke', 'scribble'])

    def test_tells_strokes_in_screen_points_and_what_a_scribble_covered(self):
        stroke, scribble = report.timeline(SUMMARY, [STROKE, SCRIBBLE])
        self.assertIn('-2.00 s  stroke 1', stroke)
        self.assertIn('3 points, 121 screen pt in 0.20 s', stroke)
        self.assertIn('scribble: 2 reversals', scribble)
        self.assertIn('covered 12345678: part 0.3, crossed True', scribble)

    def test_tells_a_stroke_beneath_that_was_too_far_out_to_ask_whether_it_was_crossed(self):
        beneath = {'stroke': '87654321-0000', 'part': 0.1, 'isCovered': False}
        scribble = {**SCRIBBLE, 'details': {**SCRIBBLE['details'], 'beneath': [beneath]}}
        self.assertIn('left 87654321: part 0.1\n', report.describe(scribble, 1) + '\n')

    def test_gives_a_stroke_as_screen_points_from_its_start(self):
        self.assertIn('(0.0, 0.0), (0.0, 60.0), (8.0, 0.0)', report.swift_points(STROKE))

    def test_draws_the_strokes_and_marks_scribbles(self):
        drawing = report.svg(SUMMARY, [STROKE, SCRIBBLE])
        self.assertIn('points="100,100 100,130 104,100"', drawing)
        self.assertIn('stroke="#16c"', drawing)


if __name__ == '__main__':
    unittest.main()
