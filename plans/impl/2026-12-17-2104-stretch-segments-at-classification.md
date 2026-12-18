# The stream records a text stretch's segments as it classifies, so the printer never rescans kinds

## Problem

`kitten-feed-unicode` is about 9% slower than at `v0.1.29`, and HEAD still
carries the cost.

- `just benchmark-confirm baseline=v0.1.29` at candidate tree `646dcff6`:
  `kitten-feed-unicode: slower (+9.85% symmetric median of 2 pairs)`. Feed time
  per execution is ~20.76 ms on the baseline against ~22.85-22.97 ms on the
  candidate. All four blocks were on AC power with nominal thermal state.
- `just benchmark-confirm baseline=4aa78095` (`origin/master`) on the same
  candidate tree reads `equivalent (+0.29%)`, so the cost is already in the
  pushed history.
- A `quick` comparison of a worktree at `9c33c2bf` against `v0.1.29` reads
  `slower (+8.74%)`. The only other commit in that range, `065434cd`, touches
  `package.nix` alone.
- `kitten-feed-ascii` and `kitten-feed-csi` show no matching slowdown.

**Mechanism.** `9c33c2bf` did not change `printTextStretch` or the code it
inlines from `printBulkSegment`. It changed `invalidateInspection`, which
changed what the optimizer inlines into `printTextStretch` and how it assigns
registers there.

- Profiles: `sample` attached to `TerminalCoreBenchmark --profile 20` on the
  byte-identical `generate unicode` fixture, built at `9c33c2bf^` and at
  `9c33c2bf`.
  - `printTextStretch` self time rises from 4.5% to 12.1% of samples. Every
    other frame's share shrinks to match.
  - Self samples rise from 559 to 1,504. The kind-scan group alone rises from
    319 to 1,211, which is 94% of the increase.
- Disassembly: in the parent, the segment-end scan
  `while segmentEnd < end, scratch.kinds[segmentEnd] == kind { segmentEnd += 1 }`
  keeps `segmentEnd` in a register. In `9c33c2bf` it lives in a stack slot that
  is loaded and stored on every pass. That makes each pass wait on the last
  one's store.

The scan runs once per scalar, so long runs of wide scalars pay the extra stack
traffic per character.

**The premise that matters.** The fault is structural, not the inlining change.
The printer rediscovers, one byte compare per scalar, boundaries the stream
already knew when it wrote each kind. That loop runs once per scalar. Its
speed depends on register choices made in an unrelated function, and any edit
to any code inlined into `printTextStretch` can move it.
`research/39/D10`'s first prototype of this design read `unicode` +3.08%
for the same reason ("re-reads it to find each segment's extent"). The shipped
version reduced that cost but kept the rescan.

## Decision

- D1. The stream records each stretch as a list of segments, not as one kind
  per scalar. A segment is a maximal run of one `TerminalStretchSegmentKind`,
  stored as its kind and its end offset. The stream knows a boundary at the
  moment it classifies a scalar whose kind differs from the open segment's
  kind, and records it then. The ASCII prefix that moves into the scratch
  becomes one `glByte` segment in one step.
- D2. `printTextStretch` walks the segments and hands each one's
  `[start, end)` to the existing writer for its kind. No writer scans kinds,
  and the per-scalar `kinds` span is deleted.
- D3. Scalars stay a separate contiguous span, and both spans keep sharing one
  temporary allocation (`research/39/D10` settled both for the bulk writers'
  loads and for the `csi` arm). The segment span holds at most
  `stretchScalarCap` entries, because a stretch can have no more segments
  than scalars.
- D4. Nothing changes in what the stream yields: action boundaries, the
  scratch cap, the ASCII-run path, and `expandedFeed` stay as they are. A
  `.single` run becomes one segment whose scalars still each go through
  `print`.

## Invariants

- I1. For any byte input and any chunking, feeding through stretches leaves
  the same terminal state and drains the same damage as the same bytes fed one
  byte per call.
- I2. The segments of a stretch tile `0..<scalarCount` exactly, in order. Each
  segment is non-empty. Two adjacent segments never share a kind. Every scalar
  in a segment is of that segment's kind.
- I3. No code in the printer reads a per-scalar kind. The type has no such
  field, so a rescan cannot be written.
- I4. No kitten arm is slower than its pre-change revision, and
  `kitten-feed-unicode` recovers to within its band of `9c33c2bf^`.

## Proof obligations

- PO1 (I1). `TerminalTextStretchTests` already compares a stretch feed with a
  one-byte-per-call feed on state and damage. It already covers interior
  joiners and consecutive singles, and `TerminalBulkRunTests` covers
  homogeneous runs of both widths across the cap. Add only the shapes neither
  covers, both compared on state and damage:
  - a stretch that ends at the scratch cap in the middle of a segment;
  - a full-cap stretch whose kind changes on every scalar, followed by another
    stretch.
- PO2 (I2). Restate the token-shape tests in `TerminalInputStreamTests` that
  assert per-scalar kinds as assertions on the logical segment list: kind
  and boundary, independent of the record's layout. Include:
  - the moved ASCII prefix as one segment;
  - a cap split;
  - a full-cap stretch whose kind changes on every scalar, followed by another
    stretch.
- PO3 (I3). Structural; the deleted span is the proof.
- PO4 (I4). The paired benchmarks decide. Run them before any commit lands:
  - `just benchmark-quick baseline=<pre-change HEAD> workload=kitten-feed-<arm>`
    on all four arms: `unicode` reads `faster`, and no arm reads `slower`.
  - `just benchmark-confirm baseline=<pre-change HEAD>`, with no cell reading
    `slower`.
  - A `quick` on `kitten-feed-unicode` against `9c33c2bf^`, reading
    `equivalent` or `faster`.
  - Re-sample the headless `unicode` feed to back up the mechanism: the
    kind-scan group is gone. A profile share cannot prove where time moved,
    so it decides nothing.
  - Record the decision-bearing values in the commit.

## Non-goals, accepted risks, rejected ideas

- OOS1. Reverting or reshaping `9c33c2bf`'s active-stream change. It is
  correct, and the profile shows it added no work, only a different register
  allocation.
- AR1. Other loops in `printTextStretch`, such as the bulk-request loop, still
  depend on the compiler's register allocation. Codex saw that loop reload
  its counter from the stack too. The paired kitten arms are the detector. A
  unit test cannot see codegen, and none should try.
- AR2. A stretch whose kind changes on every scalar writes one segment record
  per scalar where it now writes one byte. If `kitten-feed-unique-unicode`
  (base plus marks, which alternates kinds) reads `slower`, that is the cost.
  Narrow the record before falling back.
- AR3. The segment span makes the scratch larger, and every feed pays for it,
  including pure ASCII and CSI. Today it is 5 KiB. Two-byte records make it
  6 KiB, and four-byte records 8 KiB. That can move the feed's stack probe and
  generated code. If `ascii` or `csi` reads `slower`, inspect the optimized
  feed prologue before anything else.
- RI1. `@inline(never)` on the invalidation path, or any other attribute
  chosen to restore the old register allocation. It is fragile, it fixes one
  build of one compiler, and `9c33c2bf`'s binary already calls
  `invalidateInspection` out of line.
- RI2. Splitting grid damage from inspection invalidation. The profile shows no
  work there to remove.
- RI3. One action per segment. That would bring back the per-action cost that
  `research/39/D10` removed.

## Implementation discretion

- The segment record's layout (for example a `UInt16` end beside a `UInt8`
  kind, or a packed word). It is bounded by `stretchScalarCap` and decided by
  PO4.
- Whether a writer takes a segment value or `(start, end)`.

## Commit progress

- [x] C1. perf(terminal): the stream records a stretch's segments as it classifies, so the printer never rescans kinds

## Implementation notes

- The capture helper in `TerminalInputStreamCollecting.swift` checks I2 on every stretch that any
  parser suite feeds. It expands segments back into per-scalar entries, so `expandedFeed`'s
  existing check (each scalar's kind matches its classification) still covers the rest of I2. A
  mutation that let the empty ASCII prefix open a segment made the check fail on every stretch
  that starts with a non-ASCII scalar.
- `TerminalStretchSegment` is a `UInt16` end beside the one-byte kind, stride 4, which makes the
  scratch 8 KiB. No arm read `slower` (PO4), so the record was not narrowed (AR3).
- PO4 results, candidate tree `7672c6f4` against the pre-change baseline `78400ef4` (tree
  `5b43bbe5`):
  - `quick`: `kitten-feed-unicode` faster (-8.71%); `ascii` equivalent (-0.10%);
    `unique-unicode` equivalent (+0.80%); `csi` equivalent (-0.61%).
  - `confirm`: no cell `slower`. `kitten-feed-unicode` faster (-9.07%). `content-churn`
    inconclusive (-0.93%) and `kitten-feed-ascii` inconclusive (+0.76%), both in the gap between
    the equivalence band and the threshold.
  - `quick` against `065434cd` (`9c33c2bf^`, tree `2952a75e`): `kitten-feed-unicode` equivalent
    (-0.98%).
  - Headless `unicode` re-sample: `printTextStretch` self time is 2.2% of samples, against 12.1%
    at `9c33c2bf` and 4.5% at its parent.
