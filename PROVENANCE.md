# Provenance of the patch queue

The queue was exported once from the `YurtOS/firefox` fork (slice A migration).
This file records what it was exported from and where each patch came from.

## Recorded revisions (2026-10-22): slice A, Firefox 147.0.4 (historical)

This section and everything below it up to the next level-2 heading about 159 describe the
export of the queue at Firefox 147.0.4. `UPSTREAM` has since moved to 159.0; see "Rebase onto
Firefox 159.0" at the end of this file.

| What | Value |
|---|---|
| Base tag | `FIREFOX_147_0_4_RELEASE` = `310a0cc30b21a4ddf7f0826a67f73bed6b050349` (served at that commit by https://github.com/mozilla-firefox/firefox; it is the fork's merge base) |
| Source | `YurtOS/firefox` `yurt` = `dff5cf5344484c56babebf9b2495c400c03e3538` (checked with `git ls-remote` at export time; the stale local `yurt` branch was not used) |
| NightMonkey | `YurtOS/nightmonkey` `origin/yurt` = `ffb918ff3c26415f69d877f47e622cdf3196ed1a` (merged PR #8) |
| Baseline CI run | https://github.com/YurtOS/nightmonkey/actions/runs/39621345954, engine `dff5cf534448`; details in [baseline/ci-run.md](baseline/ci-run.md) |
| Queue tree | `092cc9d0409ebc66acc52def28a2ed8f30a92b5d` (`UPSTREAM` `tree`) |

## Equality

`scripts/verify-migration.sh dff5cf5344484c56babebf9b2495c400c03e3538` (with
`PQ_YURT_REPO` a clone of `YurtOS/firefox`) passes: tag + `patches/` +
`data/ics` equals the `yurt` tree with each excluded path reset to its tag
content. `git diff --name-only <tag> <yurt>` has 1,441 paths: 1,396 included
(1,231 of them the corpus under `js/src/ics`, carried as `data/ics`), 45
excluded (19 under `dom/`), none in neither list.

## Qualification (Task 10, 2026-10-22)

Full record in [baseline/qualification.md](baseline/qualification.md). The
`dist` file list of the fork build (A, built with NightMonkey's
`scripts/build-spidermonkey.sh` at `ffb918ff3c26`) is identical to the queue
build's (B, `scripts/build-engine.sh`): 2,590 entries, `baseline/dist-files.txt`.
Built at the same path, `lib/*.a` and `bin/js` are byte-identical (sha256 in
the record); built at different paths they differ only by embedded paths.
NightMonkey at `ffb918ff3c26` against B (queue tree as `firefox/`): guest tier
options all PASS, local 131/0 on both lanes, baseline and MIR-stress tiers
131/0, jit-tests 12906 passed / 0 failed (aot strict) and 13095 passed / 0
failed (interpreter), the same totals as the baseline CI run.

## Excluded paths

As in `lists/exclude.txt`: `dom/` (19 files of webidl/streams browser plumbing,
from `71f34b31f32f`), `testing/web-platform/meta` (12 files, from
`71f34b31f32f`), `.github` (fork CI: `e4571c207586`, `6a87a98c8aad`,
`6ce2bf5bb46d`), `.agents`, `.claude/skills`, `docs/agents`, `AGENTS.md`,
`CLAUDE.md` (fork agent guidance: `e4f1ee885027`, `5973320d3cf8`,
`f71f87a3c0d7`).

## Patches

Source history: the 33 non-merge commits of `310a0cc30b21..dff5cf534448`.
Each patch is the union of path-carved pieces of source commits
(`git diff <c>^1 <c> -- <paths>`, never split by hunk), limited to
`lists/include.txt` and never including `js/src/ics`. Every included path of
every source commit is in exactly one piece, and for each file the pieces stay
in history order. The merge commits add no content of their own (the replay
reproduces the `yurt` tree exactly). Author: the author with the most changed
lines in the patch, with the date of their latest source commit in it; every
other author of a piece gets a `Co-authored-by` trailer.

| Patch | Lines | Author (co-authors) | Source commits (paths) |
|---|---|---|---|
| 0001 Add the JS Streams builtin implementation | 17,239 | Trevor Elliott (Till Schneidereit) | `71f34b31f32f` (`js/src/builtin/streams`, `js/public/Stream.h`); `27c3537e91cf` |
| 0002 Wire the JS Streams builtin into the engine and shell | 2,391 | Trevor Elliott | `71f34b31f32f` (other included paths: `js/`, `modules/libpref`, `js/xpconnect`) |
| 0003 Add JSAPI to reset the Math.random seed and to query pending jobs | 102 | Till Schneidereit | `737de343a9be`, `51f29d2cfcf6` |
| 0004 Vendor the weval and wizer headers | 1,106 | Chris Fallin | `1e77c0d2599e` (`third_party/wizer`), `18566eacce39` (`third_party/weval`) |
| 0005 JS shell on WASI: add basic Wizer integration | 389 | Chris Fallin | `1e77c0d2599e` (other paths) |
| 0006 PBL: add weval annotations | 2,339 | Chris Fallin | `18566eacce39` (other paths) |
| 0007 Build fixes for the WASI target and current toolchains | 129 | Chris Fallin (Tomasz Andrzejak) | `f7d679b00ba0`; `164f660a3602` (`build/moz.configure`) |
| 0008 Add system_error to the system headers list | 27 | Chris Fallin | `164f660a3602` (`config/system-headers.mozbuild`) |
| 0009 Add hooks to allow for an external compiler | 2,492 | Chris Fallin | `164f660a3602` (other paths), `f6cb6f9ddc21` |
| 0010 Add external slot and object fuse compiler hooks | 1,391 | sunnymar (`@smarcd`) | `95b9f31de072`, `a1d957648b20`, `a2e0c4dc9fd0`, `ff2bc3770cef`, `ec6c586a7e18`, `1df0e02d6c95`, `65e96085dce8`, `2b415d0e5bc5`, `a92a5b2dc24c`, `e57dacabd598`, `f850071eda00` (all but `js/src/tests/lib`) |
| 0011 jit-test harness: fail interrupted runs and mismatched expected errors | 96 | sunnymar (`@smarcd`) | `b6bf683e9267`, `0c38bedd68b3`, `f1715f0fe944`, `04031a147589` (`js/src/tests/lib`) |
| 0012 Build fixes for wasm32-yurt-linux-musl (Yurt) | 78 | sunnymar (`@smarcd`) | `08e2eae2c260`, `c0fb41d8ebcd` (the musl hunks: `JSONPrinter`, `RandomNum`) |

Each patch keeps the author attribution of its source commit.

Source commits with no queue content: `34ecc9174ff4` (the IC corpus, now
`data/ics`), and the excluded-path commits listed above.

`data/ics/` is `js/src/ics` at `dff5cf534448` (1,232 files, including the two
executable helper scripts; one of them, `remove-duplicates.py`, is unchanged
from the tag).

No sorting patch for `GenerateCacheIRFiles.py`: the migration must be
byte-identical to `yurt`, and the shipping configuration leaves
`--enable-aot-ics` off, so the corpus is not read there. Making the generator
order-insensitive is a later queue change.

## bytecodealliance/firefox:wasi-ff147

`wasi-ff147` is at `f0c060c52260d41fc631a14cda05372ad1c2cbe1`, the merge of
cfallin's external-compiler PR into the fork. GitHub's compare of
`wasi-ff147...YurtOS:firefox:dff5cf534448` reports `ahead 23, behind 0` with
that commit as merge base: everything on `wasi-ff147` is in `yurt` and so in
this queue (patches 0001-0009). Disposition: nothing to carry; no difference.

NightMonkey branches that still name it (2026-10-22): `ci/project-gates`
(`2be1ac5abef6`) pins `bytecodealliance/firefox` `wasi-ff147` in `engine.yml`;
`ci.yml` on `cfallin/nightmonkey`, `chore/agent-guidance`,
`claude/jit-dynamic-loading-prs-su4jqh`, `fix/generated-quality-gates` and
`yurt-host` mentions `bytecodealliance/firefox` or `wasi-ff147`. NightMonkey `yurt` pins `YurtOS/firefox` `yurt`.

## Rebase onto Firefox 159.0 (slice C, 2026-11-01)

| What | Value |
|---|---|
| Base tag | `FIREFOX_159_0_RELEASE` = `9a2dc53c369c7ae5172018b35988e1d2ffeff402` |
| Queue tree | `dd0c671f0e78fa0a4ba0fb09d76c65ee246f65d6` (`UPSTREAM` `tree`, computed with `scripts/lib/patch-queue.sh` `pq_apply`/`pq_tree` over this queue plus `data/ics`) |
| NightMonkey | `YurtOS/nightmonkey` `yurt` = `9d51f6430ef3ccaa16c51782f8e4a0a1afdafda5` (merge of #23, the `ff159` engine version) |
| Design | `docs/superpowers/specs/2026-11-01-slice-c-firefox-159-design.md` (YurtOS/yurt-firefox PR #32, not merged at the time of writing); issue #29 |
| Gate evidence | run 41325722684 on PR #33: all four shards, both lanes, 0 failures, with NightMonkey `ff159` pinned at `3ccefb0` (the runtime code is identical to the pinned `9d51f64`; the difference between them is test code in `compiler/src/wasm/translate.rs` only). The gate on the final head of PR #33 re-runs it at `9d51f64`. |

The twelve patches were rebased with their intent unchanged. Nine of them had rejected hunks on 159
(0001, 0004 and 0008 applied as they were, but 0001 later needed API fixes, below). What moved, and
what was added to keep behaviour:

- **0001** streams: 159 removed `NewTenuredBuiltinClassInstance` and the iter-result template
  `GlobalObject::getOrCreateIterResultWithoutPrototypeTemplateObject`; the code now uses
  `NewBuiltinClassInstance<PipeToState>(cx, {.newKind = TenuredObject})` and builds the
  prototype-less result object directly.
- **0002** streams: re-added the `byteLength` atom 159 deleted; adapted to the removed
  `ShadowRealm.h`, `weakCaches_` and the `JSAPIRuntimeTest` rename.
- **0003** `HasJobsPending` now answers `JS::HasAnyMicroTasks(cx)` (159 removed `JobQueue::empty`).
- **0005** a plain `return 1;` in `ShellMain` became `AsVariant(1)` (explicit `Variant` constructor).
- **0006** PBL: 159 removed `ReturnFromIC` in favour of a `PblReturn` pseudo-op; the reader is built
  with a real end pointer (`code + stubInfo->codeLength()`).
- **0007** mostly superseded by 159 (it already skips the pthread check on WASI and renames the
  clang target); the `target_triple` logic is kept.
- **0009** the external word moved into `shadow::NativeObject`; the swap hook moved to
  `ProxyObject::swap`, `assignSource` to `ExclusiveSourceData`; the foreign-generator hook is also
  applied at the top of `js::ResumeGenerator` (159 resumes async code from C++, skipping the
  interpreter's `JSOp::Resume`), with recursion and Debugger no-execute checks and module
  generators excluded; `JSOP_SEMANTICS_VERSION` is 2; the private-header exporter joins the
  list-valued `CC`/`CXX` of 159 back into one command string.
- **0010** `PermutedSlots` moved from `ObjectFlag` bit 18 to 19 (159 took 18); the test helpers call
  `NewPlainObjectWithProto(cx, proto, {.allocKind = ...})` and
  `tryOptimizeConstantProperty(key, prop)`, which changed in 159; two spread guards in
  `CopyDataPropertiesNative` (159 added a copy fast path); `NativeObjectSlotSpanForTracing` is
  permuted-slot aware with a tracing-safe walk.
- **0011** shrank: 159 already fixes the expected-error status upstream.
- **0012** same changes as on 147 (the `JSONPrinter` `size_t` overload condition and the `RandomNum` arc4random condition); 159 dropped an `#include <stdlib.h>` next to the arc4random hunk, which is the only context difference.

Reviewed by Claude and Codex (each read-only); the findings and their dispositions are in the
comments of PR #33 (and the commit messages of the follow-up commits). Among them: the async-resume
hook bypass, module generators reaching the hook, and an unsafe flag read on the concurrent marking
thread; the `CacheIRReader` end pointer in 0006 was verified correct in review. Not fixed and
tracked (YurtOS/yurt-firefox#34): `NativeObject::setNeverGCThingFixedSlot` (new in 159, used by `Date`) skips the external
store check, which matters only if the external tier tags `Date` objects. `data/ics` is still the corpus from
the 147 era; it is not built into this engine (no `--enable-aot-ics`) and is carried only so the
tree hash stays byte-identical.


## Patch 0013: no await skips under an external-tier frame (2026-11-08)

Added on top of the rebased queue (the tree in `UPSTREAM` moved to `2873440f82cca6ad8c3ab2ef756a4fce9597d079`;
patches 0001-0012 are unchanged byte for byte). `js::CanSkipAwait` skips an await when the awaiting
frame is the first frame of the context's only activation, entered to resume a generator, and no job
is queued. NightMonkey's compiled frames sit on no activation, so an interpreted generator resumed
from one looked alone and skipped an await the interpreter would not (NightMonkey issue #32, split
from #24). 0013 appends a hook, `ExternalCompilerHooks::externalFramesLive(cx)`, and `CanSkipAwait`
never skips while it answers true. Null (every table that does not name it) changes nothing, so the
pinned gate passes with the current `NIGHTMONKEY_PIN`; NightMonkey implements the hook after the
engine release that carries 0013.


## Patch 0015: scripted-caller queries see the external tier's calling frame (2026-11-11)

Added after 0014 (the tree in `UPSTREAM` moved to `e1c78820b572dcaaeae6d1f51b8d76668786309d`; patches
0001-0014 are unchanged byte for byte). `JS::DescribeScriptedCaller` and
`js::DescribeScriptedCallerForCompilation` walk the engine's frames, and NightMonkey's compiled frames sit
on no activation, so a native called from one (the shell's `loadRelativeToScript`, indirect `eval`,
`new Function`) found no scripted caller, or reported the engine frame under the compiled one
(NightMonkey issue #28). 0015 appends a hook, `ExternalCompilerHooks::innermostFrame(cx, &activation)`:
the tier returns the script of its innermost calling frame and the activation that was current when it
recorded it, and the engine reports that frame instead of its iterator's unless the iterator's activation
is newer (an activation pushed after the tier's frame holds frames above it; the engine loop that owns an
activation is blocked while a tier frame it called runs on it, so an equal activation means the tier's
frame is above). Self-hosted scripts and scripts whose principals the current realm's do not subsume are never reported, as the iterators skip them. Null (every table that
does not name it) changes nothing, so the pinned gate passes with the current `NIGHTMONKEY_PIN`;
NightMonkey implements the hook after the engine release that carries 0015. The hook table is appended
to, not reordered, and `JSContext`'s layout is unchanged.


## Rebase onto Firefox 160.0 (slice D, 2026-11-12)

| What | Value |
|---|---|
| Base tag | `FIREFOX_160_0_RELEASE` = `2887d9de1f69c0e9776413da80e7ba0d1225dd9b` |
| Queue tree | `ab47fdf174a6ff3c26945d6c047731c3680bf7ac` (`UPSTREAM` `tree`, via `scripts/export-patches.sh --write`) |
| Tracking | issue #44 |

The fifteen patches 0001-0015 were rebased with their intent unchanged; patch 0016 is new on 160 (below). `git am` of the 159 queue onto 160.0 left
exactly two rejected hunks; every other patch applies as it was (their hashes and context lines changed
with the base):

- **0002** `js/src/jsapi-tests/moz.build`: 160 added `SOURCE_HEADERS += ["testsJit.h"]` where the
  `MOZ_JS_STREAMS` test list goes after; the list is added after that block.
- **0009** `js/src/debugger/Script.cpp`: the `ScriptOffset` range check (a double outside `size_t`'s range
  made the conversion undefined) is dropped: 160 rewrote the function to `mozilla::NumberEqualsInt64`
  with an explicit `0..UINT32_MAX` check, which fixes the same thing.

The engine compiles and NightMonkey runs on it: gate run 43433973014 (pin `91cf7b4`, with 0016) passed
jit-test shards 2 and 3; shard 1 failed only `arguments/bug2076663.js` (AOT lane, the no-frame-introspection
limit) and shard 4 only `regexp/bug2072420.js` (both lanes, upstream's non-Intl regexp path), and both are
excluded by NightMonkey #43. 160 re-encodes the `Value` tags again (`js/public/Value.h`: INT32 0x02,
UNDEFINED 0x06, BOOLEAN 0x08, MAGIC 0x0a, PRIVATE_GCTHING 0x0b, BIGINT 0x0d, SYMBOL 0x0f), so NightMonkey
needed `ff160` engine-version support before `NIGHTMONKEY_PIN` could move (layout-change rule). That
landed in NightMonkey (#39), and `NIGHTMONKEY_PIN` is `bcd5e0a0fe3fcc1ddef9f60b4a281b9e43dee0ab`, which also
carries the #28 caller-frame hook (#40), the ff160 jit-test exclusion fallback (#41), the ff160
`StrictConstantEq` operand fix (#42) and the ff160 exclusion lists (#43). `vm/Opcodes.h`,
`shadow/Object.h`, `ObjectFlags.h`, `Shape.h`, `Cell.h` and `JSContext.h` are identical between the patched 159 and 160 trees.


## Patch 0016: do not shrink a large buffer in place on WASI (2026-11-13)

New on 160 (`js::gc::BufferAllocator` is 160's); the tree in `UPSTREAM` moved to
`ab47fdf174a6ff3c26945d6c047731c3680bf7ac`. `BufferAllocator::shrinkLarge` frees the tail of a large buffer
with `UnmapPages(endPtr, shrinkBytes)`. On WASI `MapAlignedPages` is `posix_memalign` and `UnmapPages` is
`free()`, so that frees an interior pointer of the block and faults in `dlfree`; `arrays/shrink-large-array.js`
(a 2 MB dense array shrunk to 1 MB) trapped in both gate lanes. Upstream already returns false there on
Windows, which cannot unmap part of a region either; 0016 extends that guard to `__wasi__`, so the buffer is
reallocated by copying instead. Native builds are unaffected: there `UnmapPages` is a real partial `munmap`. Verified by gate run 43433973014.

## Rebase onto Firefox 161.0 (slice E, 2026-11-29)

| What | Value |
|---|---|
| Base tag | `FIREFOX_161_0_RELEASE` = `9c70d5d48c866afc2e581d6b7ff6de98a1371d99` |
| Queue tree | `5efd2cc88669e40c2a3bedd9cf65e4a783674d9c` (`UPSTREAM` `tree`, via `scripts/export-patches.sh --write`) |
| Tracking | issue #50 |

The sixteen patches 0001-0016 were rebased with their intent unchanged, and 0017 is new on 161 (below;
0018 has its own section at the end). The numbers in this section and the dated sections below are the ones the
patches had when written: 0017 was dropped on 2026-12-04 and the file named 0017 is now a different patch (see the last section).
`git rebase` of the 160 queue onto
161.0 stopped on two patches; every other patch applies as it was (their hashes and context lines changed
with the base):

- **0009** `js/src/vm/RealmFuses.h`, `RealmFuses.cpp`: 161 adds three realm fuses
  (`ObjectProtoHasNoIndexedPropsFuse`, `ArrayProtoHasNoIndexedPropsFuse`, `StringProtoHasNoIndexedPropsFuse`)
  where the queue adds `OptimizeStringCharOpsFuse`. Both are kept, and
  `FOR_EACH_EXTERNAL_HOOKS_REALM_FUSE` stays last in `FOR_EACH_REALM_FUSE`, so the index of
  `OptimizeStringCharOpsFuse` is three higher than on 160. `js/src/shell/js.cpp`: 161 adds
  `shell/DebugSession.h` to the include list next to the queue's `shell/CommonShellGlobals.h`. 161 also
  makes the `ObjectElements::offsetOf*` helpers `constexpr` itself, so 0009 no longer does.
  `js/src/shell/lib/moz.build` (no conflict, a link break): 161 adds `shell/DebugSession.cpp` to the
  shell's sources and `js.cpp` registers its two natives, so the queue's shell library `libjsshell.a`
  lists it too. Without it the `js` program built and passed the engine job's smoke test, but
  NightMonkey's link against `libjsshell.a` failed on `DebugSessionCreate` and `DebugSessionCommand`
  (gate run 46240837063).
- **0010** `js/src/vm/Shape.h`: 161 takes `ImmutableFlags` bit 21 for `REPLACEABLE_INITIAL_SHAPE_BIT`,
  the bit the queue used for `PERMUTED_SLOTS_BIT`. **`PERMUTED_SLOTS_BIT` is now `1 << 22`.**
  `Shape::staticAsserts` fails the build if `PERMUTED_SLOTS_BIT` overlaps a field or bit that exists
  today (for example if a rebase renumbers one onto bit 22). It cannot see a flag upstream adds later:
  C++ cannot list an enum's members, so the assert names today's. A flag appended after
  `REPLACEABLE_INITIAL_SHAPE_BIT` makes this patch's hunk fail to apply (checked against 161's header),
  which is how 161's collision surfaced. A flag inserted elsewhere with value 22 would apply silently and
  is not guarded (#52). `ObjectFlag::PermutedSlots` has no guard at all: `ObjectFlag` has no mask to
  check against, and a duplicate value there would need every flag listed.
- **0017** (dropped 2026-12-04, see "Patch 0017 dropped" at the end) `modules/libpref/init/StaticPrefList.yaml`: kept
  `javascript.options.experimental.inline_simple_field_initializers` off, its 160 default. 161 turns it
  on (and widens it from `= 0` to number literals): when every instance field of a base class qualifies,
  the constructor defines the fields itself (`InitProp`, `InitHiddenElem`) instead of calling the
  field-initializer function. NightMonkey's constructor-layout lowering types fields from the
  constructor's `SetProp` stores only, so on that shape a constructor that stores to `this` after the
  inlined fields exits on every construction, and a fields-only class publishes its layout untyped, so
  its `this`-typed methods exit on entry. Results stay correct; measured on the 160 engine
  with the pref on, a probe ran about 1.4x slower in the AOT lane (MIR exits 607 to 60,609; Claude
  review of #51). With 0017 the emitter's output is 160's, so `JSOP_SEMANTICS_VERSION` stays 2 and
  NightMonkey's `ff161` table records 2. Drop 0017, and bump the version, once NightMonkey handles the
  inlined defines (YurtOS/nightmonkey#53). The one upstream jit-test of the inlined shape,
  `fields/inline-zero-fields.js`, sets the pref itself. 0017 adds
  `fields/yurt-field-initializers-not-inlined.js`, which runs with the pref at its default and fails if
  the constructor no longer reads `.initializers`, so a rebase that drops 0017 turns the gate red.
  Checked on the 160 shell and in both NightMonkey lanes: it fails with
  `--setpref=experimental.inline_simple_field_initializers=true` and passes without. That covers the
  `= 0` class only; 160 does not inline the number-literal class, which qualifies on 161 by the
  parser's conditions (unverified without a 161 engine). 161 rewrote
  `parser/script-source-extent.js`'s class-field expectations for its default (one script fewer per
  inlined class); 0017 sets the pref in that test's `|jit-test|` line, as `fields/inline-zero-fields.js`
  does, so it keeps upstream's assertions (gate run 46258194962 failed it in both lanes without that).

Layout that NightMonkey bakes into its compiler, compared between the patched 160 and 161 trees:
`vm/Opcodes.h`, `shadow/Object.h`, `ObjectFlags.h` and `Cell.h` are identical, and
`js/public/Value.h` keeps 160's tag encoding (161 adds `ValueNullOrUndefinedBits` on top of it).
`PERMUTED_SLOTS_BIT` moved, so NightMonkey needs `ff161` engine-version support before `NIGHTMONKEY_PIN`
can move (layout-change rule). The compiler also bakes `JSContext` and `JS::Realm` offsets
(`JSCONTEXT_ZONE_OFFSET`, `JSCONTEXT_REALM_OFFSET`, `REALM_GLOBAL_OFFSET`); 161 changes members of both
classes, and NightMonkey's runtime `static_assert`s those offsets, which hold against 161's headers. Other 161 changes (the realm fuse indices after `OptimizeWeakSetPrototypeAddFuse`,
`JS::MicroTask`) reach NightMonkey only through its C++ runtime, which names them, so a rebuild picks
them up.

Not compiled on 161, as on 160: `mozconfig` enables neither the Streams builtin (0001, 0002;
`--enable-js-streams`) nor the portable baseline interpreter and its weval annotations (0006), and no lane
builds a DEBUG engine. Those patches and the queue's `#ifdef DEBUG` code are rebased by inspection only
(0006's hunk context now uses 161's five-argument `RegExpSearcherRaw`). Tracked in #52.

Gate run 46247445753 at `8d9637c` (full gate, every jit-test, pin `ff371af`, which adds the three 161 AOT
exclusions) ran the queue before 0017, so with 161's field-initializer inlining on: every shard green,
0 failed in both lanes; verified results AOT 13615, interpreter 13809. It is not evidence for the
17-patch tree, whose bytecode differs. The 17-patch run 46258194962 (pin `ae6250a`) passed shards 1-3 in
both lanes and failed only `parser/script-source-extent.js` in shard 4 (fixed in 0017, above).
`NIGHTMONKEY_PIN` is nightmonkey#48's merge, `1d89117`, and `baseline/jit-floor.txt` has the 161 floors;
the gate at the final head is the evidence for this tree.

## Patch 0018: embedded shell sources carry no build path (2026-11-29)

161's `js/src/shell/embed_source.py` (new, for the shell's DebugSession) writes
`/* Generated from <source>. */` with the absolute source path into the generated
`shell/DebugSessionSource.h` and `shell/DebugSessionHostSource.h`. With
`--enable-external-compiler-hooks` those land in `dist/include-private`
(0009's `export_private_headers.py` mirrors js/src's generated headers), so the
first `engine-v161.0-1` release dry run (run 46267038088) stopped in
`package-engine.sh`: `package-contract: include-private/shell/DebugSession*Source.h:
contains producer path /home/runner`. 0018 names the source relative to the
source tree. No other header was flagged; the contract lists every violation before it exits. The two
inputs are `js/src/debugger/DebugSession.sys.mjs` and `js/src/shell/DebugSessionHost.js`.

The queue tree moves to `d1ff6f9ce376c7ad30c55b0cfbc47bbc6856823c` (`UPSTREAM`). 0018 changes only the
comment line of those two generated headers, which are included only by `js/src/shell/DebugSession.cpp`.
The last full gate (run 46264192878, all four shards, at `74b7ffe`) ran tree `5efd2cc8`, before 0018; that
the result holds for `d1ff6f9c` is an inference from the comment-only change, not a gate result for it.
This change's own PR runs the gate's `JIT_SUBSET` on `d1ff6f9c`. PR CI does not run the packaging
step (only `release.yml` calls `engine.yml` with `package: true`), so the next release dry run is the
check for 0018. Since #53 every engine build that does not package also runs `package-engine.sh` on its
dist (`engine.yml`, "Check the package contract"), so a leak like this one now fails the pull request.

An alternative owner was considered: leaving `shell/` out of 0009's `export_private_headers.py` objdir
walk, since NightMonkey includes only the source headers `shell/jsoptparse.h` and `shell/jsshell.h`.
0018 fixes the path where it is written instead, which holds for any consumer of the headers.

## Patch 0019: GC chunks on Yurt come from mmap, not posix_memalign (2026-11-30)

Yurt builds the engine as WASI (`__wasi__`, with `__linux__` too, as in 0012), so `js/src/gc/Memory.cpp`
took its WASI branches: `MapAlignedPages` was `posix_memalign(alignment, length)` plus a `memset`, and
`UnmapPages` was `free()`. musl serves `posix_memalign(1 MiB, 1 MiB)` with length + alignment from its heap
and keeps the slack, so every 1 MiB GC chunk cost about 2 MiB of guest memory. A C probe (Yurt SDK 0.0.44,
1 GiB sandbox) allocating 1 MiB-aligned 1 MiB chunks: 256 chunks raised VmSize by 528 MiB, and 484 fit. A
Node embedding on NightMonkey that grows live objects up to a 256 MiB GC heap limit ran out of guest memory
first and crashed in `[unhandlable oom] Failed to allocate new chunk during GC`.

0019 gives Yurt (`__wasi__ && __linux__`) the native code: `MapInternal` is an anonymous `mmap` (the
requested address is a hint), `UnmapInternal` is `munmap`, and `MapAlignedPages` reserves
length + alignment - page size with `MapAlignedPagesSlow` (compiled for Yurt now) and unmaps the unaligned
head and tail, falling back to `MapAlignedPagesLastDitch`. The same probe with that scheme: 256 chunks take
257 MiB and 998 fit; chunks freed with `munmap` are reused and read zeros. Plain WASI (wasi-libc, no
`__linux__`, the gate's build) compiles the code it did before.

Unchanged on purpose: decommit (the WASI `MarkPagesUnusedSoft` still reports failure, and Yurt's 16 KiB
page differs from the GC's 4 KiB `PageSize`, so `DecommitEnabled()` is false and it is never called), the
mapped-memory counters (`RecordMemoryAlloc`/`Free` stay off on WASI), and 0016's guard, which still keeps
large buffers from shrinking in place on every WASI target. A partial `munmap` would work on Yurt now, and 0019
rewords 0016's comment to say so. The guard stays until shrinking in place is tested there.
GC chunks rely on Yurt's anonymous maps being zero-filled, as on Linux, instead of the old `memset`.

The queue tree moves to `41bd8981a63f7da581e278223cee5b691601f850` (`UPSTREAM`). The gate builds plain WASI,
where 0019 compiles nothing new, so the evidence for it is that Node embedding built for Yurt with and
without 0019: VmSize when the 256 MiB heap limit is reached went from about 820 to about 410 MiB (without
NightMonkey), and from about 885 MiB and the crash to about 475 MiB and the expected heap-limit abort
(NightMonkey, tier off).

## Patch 0020: stack captures see the external tier's frames (2026-11-30)

`SavedStacks::insertFrames` (`Error.stack`), the Error constructor's `fileName`, `lineNumber` and
`columnNumber` (`NonBuiltinFrameIter` in `vm/ErrorObject.cpp`) and `PopulateReportBlame` (an error report's
location) walk the engine's frames. NightMonkey's compiled frames sit on no activation, so an Error made in
compiled code had no compiled frames in its stack and line 0, and an uncaught exception's report lost its
location (NightMonkey issue #57). 0015's `innermostFrame` gives only the innermost calling frame's script, with no
pc and no frames below it. 0020 appends a hook, `ExternalCompilerHooks::forEachFrame(cx, frame, closure)`: the
tier calls `frame` for each of its live frames, newest first, with the frame's script, the bytecode offset it is
executing and the activation recorded when the tier entered it (`JS::ExternalTierFrame`). The engine merges them
with its own frames by 0015's rule: a tier frame is above an engine frame unless the engine frame's activation is
newer. `insertFrames` pushes them (without a frame pointer, so the live saved-frame cache never holds them);
the Error constructor and `PopulateReportBlame` take the first one that a `NonBuiltinFrameIter` would report
(`js::ExternalNonBuiltinFrame`: not self-hosted, principals subsumed) when it is above the iterator's frame.
`SavedStacks::getLocation` gains a script-and-pc overload, which the frame-iterator version now calls. A frame
whose offset is not in its script is dropped. The hook must not GC (asserted around the call); the scripts it
reports are rooted as they come. An implicit async parent is adopted only when no tier frames are left either.

Null (every table that does not name it) changes nothing, so the pinned gate passes with the current
`NIGHTMONKEY_PIN`; NightMonkey implements the hook after the engine release that carries 0020. The hook table is
appended to, not reordered (`tests/test-hook-table-order.sh` checks that every hook patch from 0013 on only
appends, and that it catches an insertion), and
`JSContext`'s layout is unchanged. The queue tree moves to `ca9645af8af9bdde4888d27aaf96976f21ca3fed`
(`UPSTREAM`).

Evidence: the three changed unified sources (`vm/ErrorObject.cpp`, `vm/ErrorReporting.cpp`,
`vm/SavedStacks.cpp`, in `Unified_cpp_js_src_vm4` and `vm12`) built against engine-v161.0-2's dist with its
recorded flags and linked into NightMonkey with its hook implementation: NightMonkey's new
`tests/jit-test/night/error-stack-frames.js` passes in both lanes, as do 40 jit-tests the AOT lane excluded
(`saved-stacks/`, `errors/capture-stack*.js`, `basic/throw-exception-stack*.js`, ...), and the differential runs
of the 34 jstests whose uncaught-exception reports differed now match.

## Patch 0017 dropped; JSOP_SEMANTICS_VERSION 3 (2026-12-04)

NightMonkey now types the public-name defines of the constructor shape 161's
`inline_simple_field_initializers` produces (YurtOS/nightmonkey#79: an enumerable `InitProp` on a constructor receiver is a constructor-layout field
add; 1325-1954 ms to 381-407 ms on a probe of 2M constructions, AOT, pref on). The patch that kept the
pref off (its 160 default) is dropped, so 161 emits its own bytecode for a base class whose fields all
qualify: `InitProp` and `InitHiddenElem` in the constructor instead of a call of `.initializers`. The
emitter's output changes, so `JSOP_SEMANTICS_VERSION` in patch 0009 (`vm/Opcodes.h`) goes from 2 to 3, as
its own comment requires; NightMonkey's `ff161` table records 3. NightMonkey types the public-name
defines only (the probe above uses public fields). Private-name fields emit `InitHiddenElem`, which still
takes the generic runtime op, so a class whose inlined fields include private names may be slower than it
was with the pref off, when the `.initializers` function ran them; results are unchanged. That optimisation
is still open (YurtOS/nightmonkey#53).

The export renumbers the queue: the old 0018, 0019 and 0020 are now 0017, 0018 and 0019. The dated sections
above keep the numbers the patches had when they were written. The queue tree moves to
`0a7e57df7447492658096660564c1d7229c25a40` (`UPSTREAM`). The dropped patch's test
`fields/yurt-field-initializers-not-inlined.js` goes with it, and `parser/script-source-extent.js` loses only
its explicit pref line: it stays in the suite and runs with upstream's default.

## Patch 0020: recursion depth limit 450 on Yurt (2026-12-23)

Wasm can check its linear-memory stack pointer but not the host's wasm stack, so WASI builds also count recursion
depth, and throw "too much recursion" at 350. The parser takes several counts per nesting level (the engine shell
parses 68 nested parentheses, 88 at 450), so Node on Yurt cannot load some valid bundles: the Pi coding agent
(1.11.0) does not start. Patch 0020 makes the limit 450 where `__wasi__` and `__linux__` are both defined (Yurt);
plain WASI keeps 350. The queue tree moves to `99d443c77b201e98e698504156b9c9bca5d399c1` (`UPSTREAM`).

No check in this repository compiles the Yurt value: `mozconfig` targets plain WASI. The change reaches Node
when YurtOS/yurt-node pins an engine release that has it, and the regression tests belong there.

Evidence: the constant was patched in the binary of the released Node (`node` 22.23.3-yurt_3, engine-v161.0-3,
two releases before this queue) and run in the playground in headless Chrome 159; no engine was built. Pi fails
to start at 350, 400 and 410 and starts at 420, 430, 440, 450, 500, 550, 600 and 650. The heaviest interpreted
pattern tried, jit-test `ion/bug1232859.js`, throws at 350, 450 (three runs each), 475, 480 and 490 (one to three
runs each) and dies with SIGSEGV at 500 and 550 (three runs each). A setter that assigns to itself throws at 550
and dies at 600, 650 and 700. At 450, 29 other unbounded or very deep recursion patterns (calls, `eval`, getters,
proxies, sort, JSON, regular expressions, ...) end as they do at 350, with no crash. The margin above 450 is
small, frame sizes depend on the build and on the browser, and other browsers were not measured.

Then on a real build: Node built from this queue (NightMonkey at `NIGHTMONKEY_PIN`, plus YurtOS/yurt-node#178) and
run the same way. Pi starts and finishes a real task, `ion/bug1232859.js` throws (three runs), and so do the setter
and the unbounded ones among 28 of the 29 other patterns; none crashes.

The count does not protect code that NightMonkey's in-process tier compiled: there `ion/bug1232859.js` and
the setter die at 350 too (YurtOS/yurt-node#177).

Plain WASI keeps 350 because its usual host has less stack. With the engine-v161.0-5 shell patched the same way
under wasmtime's default 512 KiB wasm stack, of 923 jit-tests about recursion, stacks and nesting, 13 that pass
at 350 overflow at 700, 4 at 500 and 1 at 450. The 13 pass at 700 with a 1 MiB stack.
