# Source heading color — issue 6293

The imported `span.mediumGrey` class now uses the current theme's
`onSurfaceVariant` foreground in SmartText's inline and fallback paths and in
continuous reading. An explicit inline color keeps its existing precedence.
Source text, superscript numbers and link targets are unchanged.

## Captures

The six before/after pairs use light, dark and white themes at 360×800 and
1200×800, RTL and text scale 1.3. Each image contains the actual SmartText fast
component and `ContinuousReadingParagraph`. The fixture loads FrankRuhlCLM
regular and bold, records a width witness against Ahem, and captures the existing
opaque Scaffold. The HTML is a small synthetic example of the imported class;
these are component captures rather than screenshots of the whole reported book.

All 12 images were visually reviewed. The muted heading color is the intended
change. The raised 53, body order, explicit text color, link color, highlight and
line wrapping remain the same. HtmlWidget fallback has functional coverage in
the core tests and is not shown as a third component here.

`evidence.json` records exact image/source hashes, measured fonts, color checks
and the temporary-profile isolation witness. Private temporary paths are omitted.
The source capture took place on 2026-12-01; the before phase used the four product
blobs from `a3eb8f33de67e84bbc4487f9617ca4979e922d35`. Each phase restored the
candidate's source bytes in `finally`.

## Validation

Eight feature cases fail on the baseline at their specific color or semantic
role assertions. Four baseline controls preserve existing behavior. The candidate
passes all 12 feature/control cases and 949 cases in the related consumer suites;
the two groups use disjoint test files and names. Analyze and UI lint pass.

The controls exercise actual SelectionArea copying, link activation, superscript
text and explicit-color precedence. Fast and HtmlWidget backgrounds expose a
slightly different floating-point green channel; the test requires the exact
ARGB32 value `0xFFFFEE00` and the same sRGB color space. It does not alter product
color values to satisfy equality.

## Reproduce the candidate captures

Run the fixture under `test/` so the repository's test isolation configuration
applies:

```sh
ISSUE6293_CAPTURE_PHASE=after \
ISSUE6293_CAPTURE_OUTPUT="$PWD/build/issue-6293-after" \
flutter test --no-pub --concurrency=1 \
  test/support/source_heading_capture_test.dart
```

The fixture rejects an unexpected phase, asserts an isolated profile before
store access, verifies the expected heading color and unchanged plain text,
checks every pixel is opaque, and restores widgets, debug flags and viewport
inside each test body. Running a before phase against candidate product code is
expected to fail its baseline-color assertion.

This change addresses the missing source-heading distinction. It does not infer
or change the meaning of the edition's superscript numbering.
