# Diagnostics reports

Builds from Xcode and internal TestFlight builds keep the last minute of what happened on the
canvas in memory, so that a tester can share exactly what they did when something went wrong.
Nothing leaves the device until the tester shares it. The log is compiled in for the `DEBUG`
configuration and for archives made by `scripts/testflight-internal.py`, which adds the `TESTFLIGHT`
condition; those archives are for internal testing only and can never reach the App Store. Any
other build keeps nothing and offers no report.

## Sharing a report

Tap the notebook's name at the top and choose Share Diagnostics. The share sheet offers the zip
archive to any app, such as Files, Mail or a chat.

## What a report holds

- `report.json`: the app's version and build, the device and system, the notebook's pages, and
  what the canvas shows: zoom, visible area and page frames in document points, and the tools.
- `events.jsonl`: one event per line, each with `time` (seconds since 1970), `kind` and `details`:
  - `stroke`: each point of a stroke the pen drew, as x and y in document points, seconds since
    the stroke began, force, azimuth and altitude, with the zoom it was drawn at.
  - `scribble`: how the stroke measured as a scribble, and for each stroke beneath a scribble how
    much of it lay under it and whether it was taken away.
  - `penHold`: the pen held still, the line as drawn until then, as x and y in document points,
    and whether it became a shape, was smoothed or stayed as it was.
  - `eraser`: the places the eraser passed and how many strokes there were before and after.
  - `inkCompared`: the ink changed by anything but drawing, such as the eraser or the lasso.
  - `undo`, `redo`, `tools`, `zoom`, `pencilTap` and `pencilSqueeze`.
- `pages/`: the ink of the pages in view as PencilKit data in page points, and as a picture.

## Reading a report

```sh
scripts/diagnostics-report.py <report.zip>
scripts/diagnostics-report.py <report.zip> --svg strokes.svg
scripts/diagnostics-report.py <report.zip> --points 3
```

The first prints a timeline of the events, the second draws the strokes over the page outlines,
and the third prints a stroke's points in screen points as a Swift array for a test.
