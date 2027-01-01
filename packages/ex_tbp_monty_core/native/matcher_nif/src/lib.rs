//! The arithmetic a matching step repeats once per node and once per hypothesis.
//!
//! Two questions, asked of the same graphs on every step of every episode:
//!
//! * **feature evidence** — how well do the observation's features match each
//!   stored node's? (`feature_evidence`)
//! * **neighbour evidence** — where a hypothesis says the sensor is, which of
//!   the nodes around that place matches the sensed pose best? (`neighbour_evidence`)
//!
//! In Elixir each costs a hundred-odd words per answer — tuples of columns, lists
//! of values, boxed floats — which came to a large part of a step's garbage for
//! arithmetic that is a few multiplications and a division. These are the same
//! arithmetic as loops over flat binaries.
//!
//! ## Why the rows are binaries
//!
//! The rows do not change while an episode is being matched: they are written
//! when a graph gains nodes, which is the end of a *training* episode. So they
//! are flattened once, when they are built, and every step reads the same bytes.
//!
//! A `nil` in a row is a feature that node does not have — Monty's NaN. It is
//! written as a NaN here and read back as `nil`, which is why the answer for
//! such a node is a NaN too: no evidence rather than zero evidence.
//!
//! ## What these are held to
//!
//! The Elixir modules stay the reference and stay runnable:
//! `DefaultFeatureEvidenceCalculator` for the first kernel, and
//! `HypothesesDisplacer.neighbour_evidence/5` (with the pose arithmetic around
//! it) for the second. Parity tests compare the answers exactly, and a caller
//! only takes the native path when the answers can be the same ones.

use rustler::{Binary, Env, NewBinary};

/// A column of a row, as the calculator describes it: which value of the row it
/// reads, and what kind of comparison applies.
const KIND_NUMERIC: u32 = 0;
const KIND_CIRCULAR: u32 = 1;

/// The range a circular feature wraps over. Monty's hues go round once.
const CIRCULAR_RANGE: f64 = 1.0;

/// What the index writes where a query found fewer neighbours than it asked for.
const NO_NEIGHBOUR: u32 = u32::MAX;

/// A quarter turn, in radians: the fold that makes a curvature direction
/// signless and everything else worse.
const HALF_TURN: f64 = std::f64::consts::FRAC_PI_2;

/// Always true, from the native side: the only way to know this library loaded.
#[rustler::nif]
fn available() -> bool {
    true
}

/// The feature evidence of every row, in the rows' own order.
///
/// * `rows` — `n * width` little-endian f64, one row after another, NaN where a
///   node has no value for a feature.
/// * `width` — how many values make one row.
/// * `specs` — per column, two u32: the index of the row value it reads, and its
///   kind (`0` numeric, `1` circular, `2` categorical).
/// * `params` — per column, three f64: the observed value, its tolerance, and
///   its weight.
/// * `increment` — Monty's scale for feature evidence against pose evidence.
///
/// The answer is `n` little-endian f64: the weighted mean of the columns'
/// evidence, or NaN for a node that is missing one of the values, or whose
/// columns weigh nothing.
#[rustler::nif]
fn feature_evidence<'a>(
    env: Env<'a>,
    rows: Binary,
    width: u32,
    specs: Binary,
    params: Binary,
    increment: f64,
) -> Binary<'a> {
    let width = width as usize;
    let count = rows.len().checked_div(width.saturating_mul(8)).unwrap_or(0);
    let columns = columns(specs.as_slice(), params.as_slice());

    let mut output = NewBinary::new(env, count * 8);

    for index in 0..count {
        let evidence = row_evidence(
            rows.as_slice(),
            index * width * 8,
            width,
            &columns,
            increment,
        );

        write_f64(&mut output, index, evidence);
    }

    output.into()
}

/// The best evidence around each hypothesis, given where it says the sensor is.
///
/// * `ids` — `m * k` little-endian u32: for each hypothesis, the graph nodes
///   nearest its search location, as the index answered them (`u32::MAX` where
///   there was no neighbour that far out).
/// * `k` — how many ids belong to one hypothesis.
/// * `hypotheses` — what was asked: `[queries, poses, sensed]`, being the
///   search locations (`m * 3` f64), each hypothesis' rotation (`m * 9` f64, row
///   by row) and the observation's own surface normal and first curvature
///   direction (6 f64, unturned). Grouped because they travel together.
/// * `graph` — what was asked of: `[nodes, node_pose, node_defined,
///   node_value]`, being every node's location (`n * 3` f64), its normal and
///   first curvature direction (`n * 6` f64), whether its pose was fully defined
///   (`n` f64, `0.0` for not) and what its features were worth (`n` f64).
/// * `params` — 6 f64: `flatness`, `max_match_distance`, the normal weight, the
///   curvature weight, whether the observation defined a curvature direction
///   (`1.0` or `0.0`), and the evidence of a hypothesis with no neighbour in
///   range.
///
/// The answer is `m` little-endian f64: the best evidence among each
/// hypothesis' neighbours, or `params[5]` when it has none. A caller that hands
/// over the wrong number of arrays gets no answers rather than a crash: a panic
/// would take the whole VM with it.
#[rustler::nif]
fn neighbour_evidence<'a>(
    env: Env<'a>,
    ids: Binary,
    k: u32,
    hypotheses: Vec<Binary>,
    graph: Vec<Binary>,
    params: Binary,
) -> Binary<'a> {
    let k = k as usize;
    let hypotheses_count = ids.len().checked_div(k.saturating_mul(4)).unwrap_or(0);
    let mut output = NewBinary::new(env, hypotheses_count * 8);

    let asked: Result<[Binary; 3], _> = hypotheses.try_into();
    let known: Result<[Binary; 4], _> = graph.try_into();

    let (Ok([queries, poses, sensed]), Ok([nodes, node_pose, node_defined, node_value])) =
        (asked, known)
    else {
        return output.into();
    };

    let settings = Settings::read(params.as_slice());
    let sensed = [
        f64_at(sensed.as_slice(), 0),
        f64_at(sensed.as_slice(), 8),
        f64_at(sensed.as_slice(), 16),
        f64_at(sensed.as_slice(), 24),
        f64_at(sensed.as_slice(), 32),
        f64_at(sensed.as_slice(), 40),
    ];

    for hypothesis in 0..hypotheses_count {
        let evidence = best_neighbour(
            &ids.as_slice()[hypothesis * k * 4..(hypothesis + 1) * k * 4],
            hypothesis,
            &queries,
            &poses,
            &sensed,
            &nodes,
            &node_pose,
            &node_defined,
            &node_value,
            &settings,
        );

        write_f64(&mut output, hypothesis, evidence);
    }

    output.into()
}

/// The six numbers a neighbour comparison reads, in the order they arrive.
struct Settings {
    flatness: f64,
    max_match_distance: f64,
    normal_weight: f64,
    curvature_weight: f64,
    fully_defined: bool,
    min_evidence: f64,
}

impl Settings {
    fn read(bytes: &[u8]) -> Settings {
        Settings {
            flatness: f64_at(bytes, 0),
            max_match_distance: f64_at(bytes, 8),
            normal_weight: f64_at(bytes, 16),
            curvature_weight: f64_at(bytes, 24),
            fully_defined: f64_at(bytes, 32) != 0.0,
            min_evidence: f64_at(bytes, 40),
        }
    }
}

#[allow(clippy::too_many_arguments)]
fn best_neighbour(
    ids: &[u8],
    hypothesis: usize,
    queries: &Binary,
    poses: &Binary,
    sensed: &[f64; 6],
    nodes: &Binary,
    node_pose: &Binary,
    node_defined: &Binary,
    node_value: &Binary,
    settings: &Settings,
) -> f64 {
    let [normal, curvature] = turned(&poses.as_slice()[hypothesis * 72..], sensed);
    let query = &queries.as_slice()[hypothesis * 24..];

    let mut best = f64::NEG_INFINITY;

    for slot in 0..ids.len() / 4 {
        let id = u32_at(ids, slot * 4);

        if id == NO_NEIGHBOUR {
            continue;
        }

        let id = id as usize;

        let evidence = if in_range(nodes, id, query, &normal, settings) {
            pose_evidence(node_pose, node_defined, id, &normal, &curvature, settings)
                + f64_at(node_value.as_slice(), id * 8)
        } else {
            // A neighbour beyond `max_match_distance` is no neighbour at all: it
            // says the sensor's location has nothing to do with this hypothesis,
            // which is the worst evidence there is.
            settings.min_evidence
        };

        best = best.max(evidence);
    }

    if best == f64::NEG_INFINITY {
        settings.min_evidence
    } else {
        best
    }
}

/// The sensed normal and curvature direction turned by one hypothesis' pose.
///
/// Monty stores a frame as three rows, so turning a vector is one matrix times
/// one vector. The same products in the same order as
/// `rotate_normal_and_curvature/2`, so the same floats.
fn turned(pose: &[u8], sensed: &[f64; 6]) -> [[f64; 3]; 2] {
    let [n1, n2, n3, d1, d2, d3] = *sensed;

    let rows = [
        [f64_at(pose, 0), f64_at(pose, 8), f64_at(pose, 16)],
        [f64_at(pose, 24), f64_at(pose, 32), f64_at(pose, 40)],
        [f64_at(pose, 48), f64_at(pose, 56), f64_at(pose, 64)],
    ];

    let turn = |x: f64, y: f64, z: f64| {
        [
            rows[0][0] * x + rows[0][1] * y + rows[0][2] * z,
            rows[1][0] * x + rows[1][1] * y + rows[1][2] * z,
            rows[2][0] * x + rows[2][1] * y + rows[2][2] * z,
        ]
    };

    [turn(n1, n2, n3), turn(d1, d2, d3)]
}

/// How far off its tangent plane the sensed surface lets a search stray.
fn in_range(
    nodes: &Binary,
    id: usize,
    query: &[u8],
    normal: &[f64; 3],
    settings: &Settings,
) -> bool {
    let distance = custom_distance(nodes.as_slice(), id, query, normal, settings.flatness);

    (settings.max_match_distance - distance) / settings.max_match_distance > 0.0
}

/// The distance from one search point to one node, flattened along the normal.
///
/// A plain Euclidean distance treats the search sphere as a ball; the surface a
/// sensor is looking at is not one. Adding `|dot(difference, normal)|` penalises
/// candidates that sit off the sensed tangent plane, and `flatness` scales that
/// penalty by the curvature.
fn custom_distance(nodes: &[u8], id: usize, query: &[u8], normal: &[f64; 3], flatness: f64) -> f64 {
    let difference = [
        f64_at(nodes, id * 24) - f64_at(query, 0),
        f64_at(nodes, id * 24 + 8) - f64_at(query, 8),
        f64_at(nodes, id * 24 + 16) - f64_at(query, 16),
    ];

    let magnitude = (difference[0] * difference[0]
        + difference[1] * difference[1]
        + difference[2] * difference[2])
        .sqrt();

    let along = difference[0] * normal[0] + difference[1] * normal[1] + difference[2] * normal[2];

    magnitude + along.abs() * flatness
}

/// Pose evidence in `[-1, 1]`: surface normal and first curvature direction,
/// each worth `0.5` when they match and `-0.5` when perpendicular.
fn pose_evidence(
    node_pose: &Binary,
    node_defined: &Binary,
    id: usize,
    normal: &[f64; 3],
    curvature: &[f64; 3],
    settings: &Settings,
) -> f64 {
    let stored_normal = [
        f64_at(node_pose.as_slice(), id * 48),
        f64_at(node_pose.as_slice(), id * 48 + 8),
        f64_at(node_pose.as_slice(), id * 48 + 16),
    ];

    let normal_evidence = -((angle(&stored_normal, normal) / 2.0).sin() - 0.5);

    let curvature_evidence = if settings.fully_defined {
        let stored_curvature = [
            f64_at(node_pose.as_slice(), id * 48 + 24),
            f64_at(node_pose.as_slice(), id * 48 + 32),
            f64_at(node_pose.as_slice(), id * 48 + 40),
        ];

        // A curvature direction has no sign, so 0° and 180° are equally good and
        // 90° is the worst case: that is what folding the angle at π/2 does.
        let error = HALF_TURN - (angle(&stored_curvature, curvature) - HALF_TURN).abs();
        let defined = if f64_at(node_defined.as_slice(), id * 8) != 0.0 {
            1.0
        } else {
            0.0
        };

        -(error.sin() - 0.5) * defined
    } else {
        0.0
    };

    normal_evidence * settings.normal_weight + curvature_evidence * settings.curvature_weight
}

/// The angle Monty reads off two pose directions, straight from the dot product
/// and clipped at ±1, with no normalisation — the lengths are part of the
/// comparison (see `SpatialArithmetics.get_angle/2`).
///
/// Two comparisons rather than `clamp`, because two comparisons are what the
/// reference does (`clip/3`), and a cosine that arrives as a NaN should stay one
/// rather than reach an `acos` that treats it as an argument error.
#[allow(clippy::manual_clamp)]
fn angle(a: &[f64; 3], b: &[f64; 3]) -> f64 {
    let dot = a[0] * b[0] + a[1] * b[1] + a[2] * b[2];

    dot.max(-1.0).min(1.0).acos()
}

/// One column: where to read it, how to compare it, and what it is worth.
struct Column {
    index: usize,
    kind: u32,
    value: f64,
    tolerance: f64,
    weight: f64,
}

fn columns(specs: &[u8], params: &[u8]) -> Vec<Column> {
    let count = specs.len() / 8;

    (0..count)
        .map(|column| Column {
            index: u32_at(specs, column * 8) as usize,
            kind: u32_at(specs, column * 8 + 4),
            value: f64_at(params, column * 24),
            tolerance: f64_at(params, column * 24 + 8),
            weight: f64_at(params, column * 24 + 16),
        })
        .collect()
}

fn row_evidence(rows: &[u8], base: usize, width: usize, columns: &[Column], increment: f64) -> f64 {
    if columns.is_empty() {
        return f64::NAN;
    }

    let mut total_weight = 0.0;
    let mut weighted = 0.0;

    for column in columns {
        if column.index >= width {
            return f64::NAN;
        }

        let value = f64_at(rows, base + column.index * 8);

        if value.is_nan() {
            return f64::NAN;
        }

        total_weight += column.weight;
        weighted += column.weight * column_evidence(column, value);
    }

    if total_weight == 0.0 {
        f64::NAN
    } else {
        weighted / total_weight * increment
    }
}

/// How far inside its tolerance a value sits: no difference is `1`, a difference
/// at the tolerance is `0`, and it falls off linearly in between.
fn column_evidence(column: &Column, value: f64) -> f64 {
    let difference = difference(column, value);

    if column.tolerance == 0.0 {
        // The limit of the falloff below: only an exact match has evidence.
        if difference == 0.0 {
            1.0
        } else {
            0.0
        }
    } else {
        (column.tolerance - difference).max(0.0) / column.tolerance
    }
}

fn difference(column: &Column, value: f64) -> f64 {
    match column.kind {
        KIND_CIRCULAR => {
            // The short way round, so a hue of 0.99 and one of 0.01 are
            // neighbours rather than 0.98 apart.
            let raw = value - column.value;

            (CIRCULAR_RANGE + raw)
                .abs()
                .min(raw.abs())
                .min((value - (column.value + CIRCULAR_RANGE)).abs())
        }
        KIND_NUMERIC => (value - column.value).abs(),
        _ => {
            // Anything else is a categorical match: equal or not.
            if value == column.value {
                0.0
            } else {
                1.0
            }
        }
    }
}

fn f64_at(bytes: &[u8], offset: usize) -> f64 {
    let mut raw = [0u8; 8];
    raw.copy_from_slice(&bytes[offset..offset + 8]);
    f64::from_le_bytes(raw)
}

fn u32_at(bytes: &[u8], offset: usize) -> u32 {
    let mut raw = [0u8; 4];
    raw.copy_from_slice(&bytes[offset..offset + 4]);
    u32::from_le_bytes(raw)
}

fn write_f64(binary: &mut NewBinary, index: usize, value: f64) {
    binary[index * 8..(index + 1) * 8].copy_from_slice(&value.to_le_bytes());
}

// -- where a hypothesis moves to ---------------------------------------------

/// Every hypothesis' search location after the sensor moved by `displacement`.
///
/// A hypothesis says "the sensor is here, and the object is turned this way", so
/// when the sensor moves by `d` the hypothesis moves to `pose · d` away from
/// where it was. Every hypothesis is moved, not just the likely ones: dropping
/// one would lose the path information it carries.
///
/// * `poses` — `m * 9` f64, each hypothesis' rotation row by row.
/// * `locations` — `m * 3` f64, where each hypothesis says the sensor is now.
/// * `displacement` — 3 f64, how far the sensor moved, in its own frame.
///
/// The answer is `m * 3` f64: `location + pose · displacement`, row by row.
/// This is `SpatialArithmetics.add(location, Geometry.apply(pose, displacement))`
/// in Elixir — the same three dot products, in the same order, so a test can
/// hold the two answers equal rather than close.
#[rustler::nif]
fn displaced_locations<'a>(
    env: Env<'a>,
    poses: Binary,
    locations: Binary,
    displacement: Binary,
) -> Binary<'a> {
    let count = locations.len() / 24;
    let moved = [
        f64_at(displacement.as_slice(), 0),
        f64_at(displacement.as_slice(), 8),
        f64_at(displacement.as_slice(), 16),
    ];

    let mut output = NewBinary::new(env, count * 24);

    for index in 0..count {
        let pose_at = index * 72;

        for row in 0..3 {
            let row_at = pose_at + row * 24;
            let turned = f64_at(poses.as_slice(), row_at) * moved[0]
                + f64_at(poses.as_slice(), row_at + 8) * moved[1]
                + f64_at(poses.as_slice(), row_at + 16) * moved[2];

            let ahead = f64_at(locations.as_slice(), index * 24 + row * 8) + turned;

            write_f64(&mut output, index * 3 + row, ahead);
        }
    }

    output.into()
}

/// The first index holding the highest value — numpy's `argmax`.
///
/// A learning module asks this of its evidence column more often than it asks
/// anything else: once for the most likely hypothesis, again for the second,
/// again when a goal is proposed, again when a vote is weighed. Each answer used
/// to be a decoded column.
///
/// * `column` — `m` f64.
///
/// The answer is one u32: the first of several equal maxima, and `0` for a NaN
/// column, as `Enum.max_by(&{value, index})` reads `nil` values last.
#[rustler::nif]
fn argmax_index(column: Binary) -> u32 {
    let count = column.len() / 8;
    let mut best_index = 0;
    let mut best = f64::NEG_INFINITY;

    for index in 0..count {
        let value = f64_at(column.as_slice(), index * 8);

        if value.is_nan() {
            continue;
        }

        if value > best {
            best = value;
            best_index = index;
        }
    }

    best_index as u32
}

/// The rows of a column at the given indices, in the order asked for.
///
/// Narrowing a hypothesis space is a copy: burst sampling keeps the hypotheses
/// its slopes still find plausible, which in a ten-object step is thousands of
/// rows of evidence, location and pose. Copied a row at a time in Elixir it was
/// three passes over the index list — `gather/3` in `Hypotheses` — and the copy
/// itself is what the time went on, so it is done here at the width it is asked
/// for.
///
/// * `column` — the column as `n * width` little-endian f64.
/// * `width` — how many f64 each row holds (`1` for evidence, `3` for a location,
///   `9` for a rotation).
/// * `indices` — `k` u32 little-endian, the rows to take, in the order wanted.
///
/// The answer is `k * width` f64: the rows, back to back.
#[rustler::nif]
fn gather_rows<'a>(env: Env<'a>, column: Binary, width: u32, indices: Binary) -> Binary<'a> {
    let row = width as usize * 8;
    let count = indices.len() / 4;
    let mut output = NewBinary::new(env, count * row);

    for position in 0..count {
        let index = u32_at(indices.as_slice(), position * 4) as usize;

        output[position * row..(position + 1) * row]
            .copy_from_slice(&column.as_slice()[index * row..(index + 1) * row]);
    }

    output.into()
}

// -- what a step does with the evidence column ---------------------------------

/// The index of the *second* highest value — the runner-up hypothesis.
///
/// A learning module names its best hypothesis and the next one to weigh a vote
/// between them, so this is asked once per object per step. It used to be
/// `Enum.sort_by/2` over every hypothesis decoded into a list — a decode, a
/// tuple per hypothesis and a full sort — to read one index off the end.
///
/// * `column` — `m` f64.
///
/// The answer is one u32, or `nil` for a column of fewer than two values. Ties
/// go the way `Enum.sort_by(fn {value, index} -> {value, index} end) |> Enum.at(-2)`
/// sent them: highest value wins, and among equal values the highest index sits
/// above the others — and a NaN sorts above every number, as `nil` does in
/// Elixir's term order.
#[rustler::nif]
fn second_argmax_index(column: Binary) -> Option<u32> {
    let count = column.len() / 8;

    if count < 2 {
        return None;
    }

    let mut best_index: Option<usize> = None;

    for index in 0..count {
        if best_index.is_none() || above(column.as_slice(), index, best_index.unwrap()) {
            best_index = Some(index);
        }
    }

    let mut second_index: Option<usize> = None;

    for index in 0..count {
        if Some(index) == best_index {
            continue;
        }

        if second_index.is_none() || above(column.as_slice(), index, second_index.unwrap()) {
            second_index = Some(index);
        }
    }

    second_index.map(|index| index as u32)
}

/// Whether the value at `index` sorts above the value at `other` under the
/// ordering `Enum.sort_by({value, index})` uses: numbers below nils, and
/// straight index order within each group.
fn above(bytes: &[u8], index: usize, other: usize) -> bool {
    let value = f64_at(bytes, index * 8);
    let other_value = f64_at(bytes, other * 8);

    match (value.is_nan(), other_value.is_nan()) {
        (true, false) => true,
        (false, true) => false,
        (true, true) => index > other,
        (false, false) => value > other_value || (value == other_value && index > other),
    }
}

/// The lowest evidence in the column — the threshold that updates everything.
///
/// `evidence_threshold_config: "all"` is Monty's default and what the
/// experiments run: a hypothesis is updated unless it is below every other one.
/// A step asks this once per graph, and answering it by decoding six thousand
/// floats into a list to take a minimum of them was the largest single Elixir
/// cost in a ten-object step.
///
/// * `column` — `m` f64, one value per hypothesis.
///
/// The answer is one f64, or `nil` when every value is a NaN — which is
/// `Enum.min/1`'s answer for a column of `nil`s, a NaN being greater than every
/// number in Elixir's term order.
#[rustler::nif]
fn min_value(column: Binary) -> Option<f64> {
    let count = column.len() / 8;
    let mut lowest: Option<f64> = None;

    for index in 0..count {
        let value = f64_at(column.as_slice(), index * 8);

        if value.is_nan() {
            continue;
        }

        lowest = Some(match lowest {
            Some(current) if current <= value => current,
            _ => value,
        });
    }

    lowest
}

/// The hypotheses whose evidence has reached `threshold`, in index order.
///
/// Which hypotheses an observation is worth testing is a comparison per
/// hypothesis, and a step asks it once per burst. Read out of the column as
/// bytes rather than through a decoded list.
///
/// * `evidence` — `m` f64, one value per hypothesis.
/// * `threshold` — the least evidence worth testing.
///
/// The answer is `k` u32. A NaN answer — `nil` in Elixir — fails the comparison,
/// exactly as `nil >= threshold` fails it.
#[rustler::nif]
fn indices_at_least<'a>(env: Env<'a>, evidence: Binary, threshold: f64) -> Binary<'a> {
    let count = evidence.len() / 8;

    let chosen: Vec<u32> = (0..count)
        .filter(|index| f64_at(evidence.as_slice(), index * 8) >= threshold)
        .map(|index| index as u32)
        .collect();

    let mut output = NewBinary::new(env, chosen.len() * 4);

    for (position, index) in chosen.iter().enumerate() {
        output[position * 4..(position + 1) * 4].copy_from_slice(&index.to_le_bytes());
    }

    output.into()
}

/// The hypotheses whose evidence is within `percentage` per cent of the best.
///
/// Monty's `get_possible_hypothesis_ids`: `np.where(evidence > max - max / 100 *
/// x_percent_threshold)`, once the best is above the module's object threshold.
/// A learning module asks this every step, per object, to decide what is still
/// possible — and answering it by decoding the column, taking a maximum and
/// filtering the values was a decode per step per graph.
///
/// * `evidence` — `m` f64, one value per hypothesis.
/// * `percentage` — the width of the band below the best, in per cent.
/// * `floor` — the evidence the best must exceed for there to be any answer.
///
/// The answer is `k` u32: the indices in order, and none at all when the column
/// is shorter than one value, when the best does not clear `floor`, or when any
/// value is a NaN — `np.max` propagates a NaN, and every comparison against one
/// is false, so Monty answers "nothing is possible" there. The band is strict:
/// a hypothesis exactly at `max - max * percentage / 100` is out, as `np.where`
/// with `>` leaves it out.
#[rustler::nif]
fn indices_within<'a>(env: Env<'a>, evidence: Binary, percentage: f64, floor: f64) -> Binary<'a> {
    let count = evidence.len() / 8;
    let mut best = f64::NEG_INFINITY;

    for index in 0..count {
        let value = f64_at(evidence.as_slice(), index * 8);

        if value.is_nan() {
            return NewBinary::new(env, 0).into();
        }

        if value > best {
            best = value;
        }
    }

    if count == 0 || best <= floor {
        return NewBinary::new(env, 0).into();
    }

    let threshold = best - best / 100.0 * percentage;

    let chosen: Vec<u32> = (0..count)
        .filter(|index| f64_at(evidence.as_slice(), index * 8) > threshold)
        .map(|index| index as u32)
        .collect();

    let mut output = NewBinary::new(env, chosen.len() * 4);

    for (position, index) in chosen.iter().enumerate() {
        output[position * 4..(position + 1) * 4].copy_from_slice(&index.to_le_bytes());
    }

    output.into()
}

/// The evidence column after this step: `past · past_weight + present · present_weight`.
///
/// It also answers what the most likely hypothesis earned this step, because the
/// two answers come from the same two columns and splitting them meant walking
/// each column twice more.
///
/// * `past` — `m` f64, the evidence before this step.
/// * `present` — `m` f64, what each hypothesis earned from this step's channel.
/// * `past_weight`, `present_weight` — how the two are blended.
///
/// The answer is `{m f64, f64}`: the blended column, and `present` at the first
/// index holding the highest `past` — numpy's `argmax`, which reports the first
/// of several equal maxima.
#[rustler::nif]
fn blend_evidence<'a>(
    env: Env<'a>,
    past: Binary,
    present: Binary,
    past_weight: f64,
    present_weight: f64,
) -> (Binary<'a>, f64) {
    let count = past.len() / 8;
    let mut output = NewBinary::new(env, count * 8);
    let mut best_index = 0;
    let mut best = f64::NEG_INFINITY;

    for index in 0..count {
        let before = f64_at(past.as_slice(), index * 8);

        // NaN is the reference's `nil`, which never wins a comparison.
        if !before.is_nan() && before > best {
            best = before;
            best_index = index;
        }

        let blended = before * past_weight + f64_at(present.as_slice(), index * 8) * present_weight;

        write_f64(&mut output, index, blended);
    }

    (output.into(), f64_at(present.as_slice(), best_index * 8))
}

// -- which nodes are worth a hypothesis ---------------------------------------

/// The nodes whose feature evidence is highest, lowest first among the chosen.
///
/// A burst puts its new hypotheses where the stored nodes matched the
/// observation best, so it needs the top `count` of a column of `m` answers.
/// Elixir did that by decoding every answer into a boxed float, pairing it with
/// its index, and sorting the whole column — once per channel per burst — to
/// keep a few hundred of them.
///
/// * `evidence` — `m` f64, one feature-evidence answer per node, NaN where the
///   node has no features.
/// * `count` — how many of the highest to name.
///
/// The answer is `min(count, m)` u32, in the reference's order: by evidence
/// ascending and, among equals, by index ascending, taking the last `count` —
/// which is what `Enum.sort_by(&{evidence, index}) |> Enum.take(-count)` says.
/// A NaN sorts above every number there, as it does in Elixir, where the same
/// answer is `nil` and an atom sorts after a float.
#[rustler::nif]
fn top_indices<'a>(env: Env<'a>, evidence: Binary, count: u32) -> Binary<'a> {
    let total = evidence.len() / 8;
    let count = (count as usize).min(total);

    // `f64::total_cmp` is not the reference's order (it separates zeroes and
    // sorts infinities differently); the key is what Elixir compares, built once
    // so that the comparator neither re-reads the column nor re-tests for NaN.
    let mut order: Vec<(u8, f64, usize)> = (0..total)
        .map(|index| {
            let answer = f64_at(evidence.as_slice(), index * 8);

            if answer.is_nan() {
                (1u8, 0.0, index)
            } else {
                (0u8, answer, index)
            }
        })
        .collect();

    let compare = |left: &(u8, f64, usize), right: &(u8, f64, usize)| {
        left.0
            .cmp(&right.0)
            .then(left.1.partial_cmp(&right.1).unwrap())
            .then(left.2.cmp(&right.2))
    };

    // Only the boundary of the last `count` has to be found: one partition puts
    // every chosen answer after it, and the tail alone is sorted. A full sort
    // orders the thousands of nodes that are never chosen, which is most of a
    // graph a step looks at.
    let from = total - count;

    if from > 0 && from < total {
        order.select_nth_unstable_by(from, compare);
    }

    order[from..].sort_by(compare);

    let mut output = NewBinary::new(env, count * 4);

    for (position, (_, _, index)) in order[from..].iter().enumerate() {
        let bytes = (*index as u32).to_le_bytes();
        output[position * 4..(position + 1) * 4].copy_from_slice(&bytes);
    }

    output.into()
}

// -- what one channel's evidence adds to every hypothesis ---------------------

/// One channel's evidence, spread over the whole hypothesis set.
///
/// A kernel answers for the hypotheses worth testing; every other hypothesis is
/// untouched by this observation and must not be rewarded for it either, so it
/// earns the worst of what was tested, floored at zero. Doing that in Elixir
/// meant a map lookup and a tuple per hypothesis per channel, on every step.
///
/// * `totals` — `m` f64, what each hypothesis has earned from the channels so
///   far, in hypothesis order.
/// * `tested` — `k` u32, the indices of the hypotheses a kernel answered for.
/// * `values` — `k` f64, what it answered for each of them, in the same order.
///
/// The answer is `m` f64: `total + value` for a tested hypothesis and
/// `total + max(min(values), 0)` for the rest — the same sums in the same order
/// as the reference, which is `HypothesesDisplacer.evidence_to_add/7` in Elixir.
#[rustler::nif]
fn spread_add<'a>(env: Env<'a>, totals: Binary, tested: Binary, values: Binary) -> Binary<'a> {
    let count = totals.len() / 8;
    let tested_count = tested.len() / 4;

    let mut skipped = f64::INFINITY;

    for index in 0..(values.len() / 8) {
        skipped = skipped.min(f64_at(values.as_slice(), index * 8));
    }

    // `Enum.min/1` over an empty answer would raise in Elixir; nothing tested
    // means nothing was earned, and zero is the floor either way.
    let skipped = if skipped.is_finite() {
        skipped.max(0.0)
    } else {
        0.0
    };

    let mut row: Vec<f64> = (0..count)
        .map(|index| f64_at(totals.as_slice(), index * 8))
        .collect();

    let mut answered = vec![false; count];

    for index in 0..tested_count {
        let hypothesis = u32_at(tested.as_slice(), index * 4) as usize;

        if hypothesis < count {
            row[hypothesis] += f64_at(values.as_slice(), index * 8);
            answered[hypothesis] = true;
        }
    }

    for index in 0..count {
        if !answered[index] {
            row[index] += skipped;
        }
    }

    let mut output = NewBinary::new(env, count * 8);

    for (index, value) in row.iter().enumerate() {
        write_f64(&mut output, index, *value);
    }

    output.into()
}

// -- how fast each hypothesis is learning -------------------------------------

/// The average per-channel slope of every hypothesis' evidence window.
///
/// A learning module drops hypotheses whose evidence is not merely low but
/// *falling*, and "falling" has to be comparable between a step fed by one
/// sensor and a step fed by three: each step's difference is divided by the
/// number of channels that contributed at the later slot of the pair.
///
/// The windows are a ring, because every hypothesis' window slides by one slot
/// on the same update: `cursor` names the slot the next update overwrites, which
/// is also the oldest value in every window, and the window in order is
/// `cursor, cursor + 1, … wrap`. Sliding therefore costs one write per
/// hypothesis and no rebuilding of windows at all.
///
/// * `evidence` — `m * window` f64, one row per hypothesis, NaN for a slot that
///   has not been filled yet.
/// * `channels` — `window - 1` f64, the channel count at the later slot of each
///   consecutive pair, oldest first.
/// * `window` — how many slots a window has.
/// * `cursor` — the slot the next update writes, and the oldest value now.
///
/// The answer is `m` f64: the mean of the steps that have two observations, or
/// NaN for a window that has none — the reference's `nil`, which a slope of zero
/// must not be mistaken for.
#[rustler::nif]
fn window_slopes<'a>(
    env: Env<'a>,
    evidence: Binary,
    channels: Binary,
    window: u32,
    cursor: u32,
) -> Binary<'a> {
    let window = window as usize;
    let cursor = cursor as usize;
    let count = if window == 0 {
        0
    } else {
        evidence.len() / (window * 8)
    };

    let mut output = NewBinary::new(env, count * 8);

    for hypothesis in 0..count {
        let slope = slope_at(
            evidence.as_slice(),
            channels.as_slice(),
            window,
            cursor,
            hypothesis,
        );
        write_f64(&mut output, hypothesis, slope);
    }

    output.into()
}

/// One hypothesis' slope, NaN where its window has no pair of filled slots.
fn slope_at(
    evidence: &[u8],
    channels: &[u8],
    window: usize,
    cursor: usize,
    hypothesis: usize,
) -> f64 {
    let row = hypothesis * window * 8;
    let mut sum = 0.0;
    let mut observed = 0;

    for slot in 0..window.saturating_sub(1) {
        let older = f64_at(evidence, row + ((cursor + slot) % window) * 8);
        let newer = f64_at(evidence, row + ((cursor + slot + 1) % window) * 8);

        // A slot that was never filled, or a pair that spans the fill
        // boundary, contributes nothing — Monty's NaN-skipping mean.
        if older.is_nan() || newer.is_nan() {
            continue;
        }

        let channels_here = f64_at(channels, slot * 8);

        if channels_here.is_nan() {
            continue;
        }

        sum += (newer - older) / channels_here;
        observed += 1;
    }

    if observed == 0 {
        f64::NAN
    } else {
        sum / observed as f64
    }
}

/// The largest finite slope any hypothesis has, or `nil`.
///
/// A burst starts when evidence stops moving, so a step asks every object it
/// knows for its largest slope and for nothing else. Monty reads
/// `np.max(slopes[np.isfinite(slopes)])` — one number out of a column of
/// thousands, the same question `min_value` answers — but here the column is
/// bytes, and decoding it into terms to compare them made every graph's slopes a
/// list of floats on every step: a quarter of a million of them on a
/// seventy-seven-object step.
///
/// * `evidence`, `channels`, `window`, `cursor` — as `window_slopes` takes them.
///
/// A slope that is not finite is skipped, exactly as `np.isfinite` never lets
/// one into the maximum; the answer is `nil` when no hypothesis has one.
#[rustler::nif]
fn max_slope(evidence: Binary, channels: Binary, window: u32, cursor: u32) -> Option<f64> {
    let window = window as usize;
    let cursor = cursor as usize;
    let count = if window == 0 {
        0
    } else {
        evidence.len() / (window * 8)
    };

    let mut largest: Option<f64> = None;

    for hypothesis in 0..count {
        let slope = slope_at(
            evidence.as_slice(),
            channels.as_slice(),
            window,
            cursor,
            hypothesis,
        );

        if !slope.is_finite() {
            continue;
        }

        largest = Some(match largest {
            Some(best) if best >= slope => best,
            _ => slope,
        });
    }

    largest
}

/// Which hypotheses a slope threshold keeps, one byte each: `1` kept, `0` not.
///
/// The question a module asks of its slopes is almost always this one, and
/// answering it here is the difference between two crossings: the slopes never
/// become Elixir terms, so nothing is boxed and nothing is decoded. The rule is
/// the reference's, in the reference's order:
///
/// `keep = age < min_age || (slope is not NaN && slope >= threshold)`
///
/// * `evidence`, `channels`, `window`, `cursor` — as `window_slopes` takes them.
/// * `ages` — `count` u32, how many updates each hypothesis has survived.
/// * `min_age` — the age at which a hypothesis may be removed.
/// * `threshold` — the slope a hypothesis must reach to be kept.
#[rustler::nif]
fn keep_mask<'a>(
    env: Env<'a>,
    evidence: Binary,
    channels: Binary,
    window: u32,
    cursor: u32,
    ages: Binary,
    min_age: u32,
    threshold: f64,
) -> Binary<'a> {
    let window = window as usize;
    let cursor = cursor as usize;
    let count = if window == 0 {
        0
    } else {
        evidence.len() / (window * 8)
    };

    let mut output = NewBinary::new(env, count);

    for hypothesis in 0..count {
        let age = u32_at(ages.as_slice(), hypothesis * 4);
        let slope = slope_at(
            evidence.as_slice(),
            channels.as_slice(),
            window,
            cursor,
            hypothesis,
        );
        let keep = age < min_age || (!slope.is_nan() && slope >= threshold);

        output[hypothesis] = if keep { 1 } else { 0 };
    }

    output.into()
}

/// One step's evidence written into one slot of every hypothesis' window.
///
/// The windows are a ring and a step moves all of them at once, so one column is
/// written at the same offset in every row and nothing else in the binary moves.
/// In Elixir that meant a three-part iolist per hypothesis and one flatten over
/// all of them — 24 words a hypothesis, 19 306 calls a step.
///
/// * `evidence` — `rows * stride` bytes: one window per hypothesis.
/// * `values` — `rows` f64, what this step's evidence was.
/// * `offset` — where in a row the slot sits.
/// * `stride` — a row's length in bytes.
///
/// The answer is the same bytes with that column replaced, which is what
/// `EvidenceSlopeTracker.update/3` hands on to the next step.
#[rustler::nif]
fn write_slot<'a>(
    env: Env<'a>,
    evidence: Binary,
    values: Binary,
    offset: u32,
    stride: u32,
) -> Binary<'a> {
    let offset = offset as usize;
    let stride = stride as usize;
    let count = evidence.len();
    let mut output = NewBinary::new(env, count);

    output[0..count].copy_from_slice(evidence.as_slice());

    if stride == 0 {
        return output.into();
    }

    let rows = count / stride;
    // The slot never runs past the end of a row, and a row is at least one slot.
    let width = 8.min(stride.saturating_sub(offset));

    for row in 0..rows {
        let from = row * 8;
        let to = row * stride + offset;
        output[to..to + width].copy_from_slice(&values.as_slice()[from..from + width]);
    }

    output.into()
}

// -- the patch's surface -----------------------------------------------------

/// The principal curvatures at the middle of a patch, and their directions.
///
/// * `points` — `count * stride` f64, one row per pixel: the three coordinates
///   and then the on-surface mask, last of all. A patch is 64×64 pixels here, so
///   this is the largest thing a step hands over — and the reason the fit below
///   is a loop rather than a hundred lists.
/// * `stride` — how many values make one row.
/// * `center_id` — the index of the pixel the sensor is looking at.
/// * `normal` — the surface normal there, from `surface_normal_total_least_squares`.
/// * `params` — two f64: the width of the Gaussian that weights the fit as a
///   fraction of the patch, and whether to weight it (`0.0` is not).
///
/// The answer is nine f64: `pc1`, `pc2`, the two curvature directions (three
/// values each) and whether they mean anything (`1.0` or `0.0`). Zeros and a zero
/// where the reference answers `nil`.
///
/// ## What this is held to
///
/// `SensorProcessing.principal_curvatures/4` is the reference, and this is its
/// arithmetic in its own order: the patch in units of its largest offset, the
/// Gaussian weights normalised over the whole patch, the weighted moments summed
/// over the same points in the same order, the same Jacobi sweeps for the rank
/// test and the elimination with the same tolerance, the same Cholesky reduction
/// of the two fundamental forms. A parity test compares them on awkward patches
/// and requires equal floats.
#[rustler::nif]
fn principal_curvatures<'a>(
    env: Env<'a>,
    points: Binary,
    stride: u32,
    center_id: u32,
    normal: Binary,
    params: Binary,
) -> Binary<'a> {
    let mut output = NewBinary::new(env, 9 * 8);
    let answer = curvatures_at(
        points.as_slice(),
        stride as usize,
        center_id as usize,
        normal.as_slice(),
        params.as_slice(),
    );

    for (index, value) in answer.iter().enumerate() {
        write_f64(&mut output, index, *value);
    }

    output.into()
}

/// Zeros, a zero direction pair and `false`: nothing is defined at this pixel.
const NO_CURVATURES: [f64; 9] = [0.0; 9];

fn curvatures_at(
    points: &[u8],
    stride: usize,
    centre: usize,
    normal: &[u8],
    params: &[u8],
) -> [f64; 9] {
    if stride < 4 {
        return NO_CURVATURES;
    }

    let count = points.len() / (stride * 8);

    if count == 0 || centre >= count {
        return NO_CURVATURES;
    }

    let mask_offset = (stride - 1) * 8;
    let mask = |index: usize| f64_at(points, index * stride * 8 + mask_offset);
    let point = |index: usize| {
        [
            f64_at(points, index * stride * 8),
            f64_at(points, index * stride * 8 + 8),
            f64_at(points, index * stride * 8 + 16),
        ]
    };

    // The middle pixel decides whether there is a surface to fit at all.
    if mask(centre) <= 0.0 {
        return NO_CURVATURES;
    }

    let origin = point(centre);
    let normal = [f64_at(normal, 0), f64_at(normal, 8), f64_at(normal, 16)];
    let patch_fraction = f64_at(params, 0);
    let weighted = f64_at(params, 8) != 0.0;

    // Every on-object row, in patch order, as an offset from the middle, and the
    // largest of those offsets' components.
    let on_object: Vec<usize> = (0..count).filter(|index| mask(*index) > 0.0).collect();
    let mut offsets: Vec<[f64; 3]> = Vec::with_capacity(on_object.len());
    let mut length_scale = 0.0_f64;

    for index in &on_object {
        let [x, y, z] = point(*index);
        let offset = [x - origin[0], y - origin[1], z - origin[2]];

        length_scale = offset
            .iter()
            .fold(length_scale, |largest, value| largest.max(value.abs()));

        offsets.push(offset);
    }

    if length_scale == 0.0 {
        return NO_CURVATURES;
    }

    // In units of the patch's own size, so the same surface at two distances
    // reads the same.
    let inverse_scale = 1.0 / length_scale;

    for offset in offsets.iter_mut() {
        *offset = scale3(offset, inverse_scale);
    }

    let Some((across_direction, down_direction)) = tangent_frame(&normal) else {
        return NO_CURVATURES;
    };

    // The height is measured along the normal as it was given, the frame's own
    // being its normalised image.
    let across: Vec<f64> = offsets
        .iter()
        .map(|offset| dot3(offset, &across_direction))
        .collect();
    let down: Vec<f64> = offsets
        .iter()
        .map(|offset| dot3(offset, &down_direction))
        .collect();
    let heights: Vec<f64> = offsets.iter().map(|offset| dot3(offset, &normal)).collect();
    let weights = fit_weights(count, centre, patch_fraction, &on_object, weighted);

    let Some(coefficients) = fit_quadratic_surface(&across, &down, &heights, &weights) else {
        return NO_CURVATURES;
    };

    let [_, h_u, h_v, h_uu, h_uv, h_vv] = coefficients.as_slice() else {
        return NO_CURVATURES;
    };

    let (first_form, second_form) = fundamental_forms(*h_u, *h_v, *h_uu, *h_uv, *h_vv);

    let Some(eigen) = generalized_symmetric_eigen(&second_form, &first_form) else {
        return NO_CURVATURES;
    };

    // Ascending, so the larger curvature is the last pair.
    let [(pc2, _direction_2), (pc1, direction)] = eigen.as_slice() else {
        return NO_CURVATURES;
    };

    // `across · u + down · v`, added to the empty sum in that order, as the
    // reference's reduction adds them.
    let parts = [
        add3(&[0.0, 0.0, 0.0], &scale3(&across_direction, direction[0])),
        scale3(&down_direction, direction[1]),
    ];
    let direction_sum = add3(&parts[0], &parts[1]);

    let Some(pc1_direction) = normalise3(direction_sum) else {
        return NO_CURVATURES;
    };

    // The cross product that completes the frame, which is what makes the two
    // directions orthonormal by construction.
    let pc2_direction = cross3(&normal, &pc1_direction);

    [
        pc1 / length_scale,
        pc2 / length_scale,
        pc1_direction[0],
        pc1_direction[1],
        pc1_direction[2],
        pc2_direction[0],
        pc2_direction[1],
        pc2_direction[2],
        1.0,
    ]
}

/// The tangent frame of a surface normal — Monty's `TangentFrame`.
///
/// `u` is `[0, 1, 0] × n`, or `[0, 0, 1] × n` where the normal is (anti)parallel
/// to the y axis, and `v` is `n × u`. `None` where the reference raises: a normal
/// of no length, or a frame that reaches a direction of no length.
fn tangent_frame(surface_normal: &[f64; 3]) -> Option<([f64; 3], [f64; 3])> {
    let normal = normalise3(*surface_normal)?;
    let y_axis = [0.0, 1.0, 0.0];

    // `SpatialArithmetics.parallel?/2`: one minus the absolute dot product
    // against the default tolerance.
    let axis = if 1.0 - dot3(&y_axis, &normal).abs() < 1.0e-6 {
        [0.0, 0.0, 1.0]
    } else {
        y_axis
    };

    let across = normalise3(cross3(&axis, &normal))?;
    let down = normalise3(cross3(&normal, &across))?;

    Some((across, down))
}

/// A Gaussian per pixel, normalised over the whole patch, then the on-object ones.
///
/// The reference normalises over every pixel and only then keeps the ones on the
/// object, which is why the weights of a patch hanging off the object's edge do
/// not add up to one — and why this does the same. An unweighted fit weights each
/// of them the same.
fn fit_weights(
    count: usize,
    centre: usize,
    patch_fraction: f64,
    on_object: &[usize],
    weighted: bool,
) -> Vec<f64> {
    if !weighted {
        return vec![1.0; on_object.len()];
    }

    // `patch_width/1`: the patch is square and its rows are one pixel each.
    let width = (count as f64).sqrt().round() as usize;
    let sigma = width as f64 / patch_fraction;
    let normaliser = (2.0 * std::f64::consts::PI).sqrt() * sigma;
    let centre_row = (centre / width) as i64;
    let centre_column = (centre % width) as i64;

    let raw = |index: usize| {
        let row = (index / width) as i64;
        let column = (index % width) as i64;
        let distance = (((row - centre_row) * (row - centre_row)
            + (column - centre_column) * (column - centre_column)) as f64)
            .sqrt();

        1.0 / normaliser * (-distance * distance / (2.0 * sigma * sigma)).exp()
    };

    let total: f64 = (0..count).map(raw).fold(0.0, |sum, weight| sum + weight);

    on_object.iter().map(|index| raw(*index) / total).collect()
}

/// The six terms of the quadric — `h₀ + h_u·u + h_v·v + h_uu·u²/2 + h_uv·u·v +
/// h_vv·v²/2` — as the monomial each one is: its exponents in `u` and `v`, and
/// the half the second derivatives bring.
const QUADRIC_TERMS: [(usize, usize, f64); 6] = [
    (0, 0, 1.0),
    (1, 0, 1.0),
    (0, 1, 1.0),
    (2, 0, 0.5),
    (1, 1, 1.0),
    (0, 2, 0.5),
];

/// Every weighted moment of the patch, in one walk over its points.
///
/// `moments[i][j]` is `Σ w·uⁱ·vʲ` with `i + j ≤ 4`, `rights[i][j]` the same with
/// the height in it (`i + j ≤ 2`). Every cell of the normal equations is one of
/// those moments, so the six-by-six matrix is read off them rather than built and
/// multiplied out.
struct Moments {
    moments: [[f64; 5]; 5],
    rights: [[f64; 3]; 3],
}

fn weighted_moments(across: &[f64], down: &[f64], heights: &[f64], weights: &[f64]) -> Moments {
    let mut moments = Moments {
        moments: [[0.0; 5]; 5],
        rights: [[0.0; 3]; 3],
    };

    for index in 0..across.len() {
        let u = across[index];
        let v = down[index];
        let h = heights[index];
        let w = weights[index];

        let wu = w * u;
        let wv = w * v;
        let wu2 = wu * u;
        let wuv = wu * v;
        let wv2 = wv * v;
        let wu3 = wu2 * u;
        let wu2v = wu2 * v;
        let wuv2 = wuv * v;
        let wv3 = wv2 * v;
        let wh = w * h;

        moments.moments[0][0] += w;
        moments.moments[1][0] += wu;
        moments.moments[0][1] += wv;
        moments.moments[2][0] += wu2;
        moments.moments[1][1] += wuv;
        moments.moments[0][2] += wv2;
        moments.moments[3][0] += wu3;
        moments.moments[2][1] += wu2v;
        moments.moments[1][2] += wuv2;
        moments.moments[0][3] += wv3;
        moments.moments[4][0] += wu3 * u;
        moments.moments[3][1] += wu3 * v;
        moments.moments[2][2] += wu2v * v;
        moments.moments[1][3] += wuv2 * v;
        moments.moments[0][4] += wv3 * v;

        moments.rights[0][0] += wh;
        moments.rights[1][0] += wh * u;
        moments.rights[0][1] += wh * v;
        moments.rights[2][0] += wh * u * u;
        moments.rights[1][1] += wh * u * v;
        moments.rights[0][2] += wh * v * v;
    }

    moments
}

/// The weighted least-squares fit of the quadric's six coefficients:
/// `Xᵀ W X c = Xᵀ W h`, solved when `Xᵀ W X` has full rank.
///
/// `None` where the reference answers `:undetermined` — a patch of fewer than six
/// on-object points, or one whose points lie on a conic, leaves the matrix short
/// — and where the elimination finds no solution.
fn fit_quadratic_surface(
    across: &[f64],
    down: &[f64],
    heights: &[f64],
    weights: &[f64],
) -> Option<Vec<f64>> {
    let Moments { moments, rights } = weighted_moments(across, down, heights, weights);

    let mut normal_matrix = vec![vec![0.0; QUADRIC_TERMS.len()]; QUADRIC_TERMS.len()];

    for (row, (u_exponent, v_exponent, scale)) in QUADRIC_TERMS.iter().enumerate() {
        for (column, (other_u, other_v, other_scale)) in QUADRIC_TERMS.iter().enumerate() {
            normal_matrix[row][column] =
                scale * other_scale * moments[u_exponent + other_u][v_exponent + other_v];
        }
    }

    let right: Vec<f64> = QUADRIC_TERMS
        .iter()
        .map(|(u_exponent, v_exponent, scale)| scale * rights[*u_exponent][*v_exponent])
        .collect();

    if full_rank(&normal_matrix) {
        solve(&normal_matrix, &right)
    } else {
        None
    }
}

/// Full rank by the same test numpy makes: no eigenvalue of `Xᵀ W X` is within a
/// relative `1e-12` of the largest.
fn full_rank(normal_matrix: &[Vec<f64>]) -> bool {
    let eigenvalues: Vec<f64> = symmetric_eigen(normal_matrix)
        .into_iter()
        .map(|(value, _vector)| value)
        .collect();

    let largest = eigenvalues
        .iter()
        .fold(0.0_f64, |largest, value| largest.max(value.abs()));
    let threshold = largest * 1.0e-12;

    eigenvalues
        .iter()
        .filter(|value| value.abs() > threshold)
        .count()
        == eigenvalues.len()
}

/// The first and second fundamental forms of the fitted surface, from the six
/// coefficients: the first measures lengths on it, the second how it bends, and
/// the principal curvatures are the eigenpairs of one against the other.
fn fundamental_forms(
    h_u: f64,
    h_v: f64,
    h_uu: f64,
    h_uv: f64,
    h_vv: f64,
) -> ([[f64; 2]; 2], [[f64; 2]; 2]) {
    let first_form = [[1.0 + h_u * h_u, h_u * h_v], [h_u * h_v, 1.0 + h_v * h_v]];
    let curvature = 1.0 / (1.0 + h_u * h_u + h_v * h_v).sqrt();
    let second_form = [
        [h_uu * curvature, h_uv * curvature],
        [h_uv * curvature, h_vv * curvature],
    ];

    (first_form, second_form)
}

/// The eigenvalues and eigenvectors of `second · x = λ · first · x`, ascending.
///
/// `first` is symmetric and positive definite, so its Cholesky factor
/// `first = L·Lᵀ` reduces the problem to the symmetric `L⁻¹ second L⁻ᵀ y = λ y`,
/// whose eigenvector `y` answers the direction `x = L⁻ᵀ y` that goes with it.
/// `None` when `first` is not positive definite — where scipy raises.
///
/// The two-by-two eigenproblem is solved by `two_by_two` — LAPACK `dsteqr`'s
/// path — because that is what decides the sign of the direction Monty carries.
fn generalized_symmetric_eigen(
    second: &[[f64; 2]; 2],
    first: &[[f64; 2]; 2],
) -> Option<Vec<(f64, [f64; 2])>> {
    let (l11, l21, l22) = cholesky(first)?;

    // `LinearAlgebra.inverse_of_lower/1` and its transpose: the lower triangle's
    // inverse is lower, and `x = L⁻ᵀ y` needs the transpose of it.
    let inverse_lower = [[1.0 / l11, 0.0], [-l21 / (l11 * l22), 1.0 / l22]];
    let inverse_transposed = transpose2(&inverse_lower);

    let reduced = multiply2(&inverse_lower, &multiply2(second, &inverse_transposed));

    Some(
        two_by_two(&reduced)
            .into_iter()
            .map(|(value, vector)| {
                let direction = [
                    dot2(&inverse_transposed[0], &vector),
                    dot2(&inverse_transposed[1], &vector),
                ];

                (value, direction)
            })
            .collect(),
    )
}

/// LAPACK's `DLAMCH('E')` and `DLAMCH('S')`: the unit roundoff and the smallest
/// positive normal number, which `dsteqr`'s two-by-two case compares against.
const MACHINE_EPSILON: f64 = 1.110_223_024_625_156_5e-16;
const SAFE_MINIMUM: f64 = 2.225_073_858_507_201_4e-308;

/// A two-by-two symmetric eigenproblem the way LAPACK's `dsteqr` solves it,
/// which is what scipy's `eigh` ends in for two fundamental forms.
///
/// An off-diagonal at rounding level is no off-diagonal at all: the matrix is
/// the two axes, in that order, and nothing turns. Otherwise `dlaev2` answers
/// the rotation, whose columns are its two eigenvectors — and the eigenvalues
/// are ordered ascending with their columns, as `dsteqr` orders them.
fn two_by_two([[d1, _], [e, d2]]: &[[f64; 2]; 2]) -> Vec<(f64, [f64; 2])> {
    let mut pairs =
        if e * e <= MACHINE_EPSILON * MACHINE_EPSILON * d1.abs() * d2.abs() + SAFE_MINIMUM {
            vec![(*d1, [1.0, 0.0]), (*d2, [0.0, 1.0])]
        } else {
            let (rt1, rt2, cosine, sine) = dlaev2(*d1, *e, *d2);

            vec![(rt1, [cosine, sine]), (rt2, [-sine, cosine])]
        };

    // A stable sort by value, as `Enum.sort_by(&elem(&1, 0))` is.
    pairs.sort_by(|left, right| {
        left.0
            .partial_cmp(&right.0)
            .unwrap_or(std::cmp::Ordering::Equal)
    });

    pairs
}

/// LAPACK's `dlaev2`: the eigendecomposition of `[[a, b], [b, c]]`, answering
/// the eigenvalue of larger magnitude with its eigenvector and the other one.
///
/// Written out operation for operation: the vector is the one a run steers by,
/// and its sign is this routine's.
fn dlaev2(a: f64, b: f64, c: f64) -> (f64, f64, f64, f64) {
    let sm = a + c;
    let df = a - c;
    let adf = df.abs();
    let tb = b + b;
    let ab = tb.abs();

    let (acmx, acmn) = if a.abs() > c.abs() { (a, c) } else { (c, a) };

    let rt = if adf > ab {
        adf * (1.0 + (ab / adf).powi(2)).sqrt()
    } else if adf < ab {
        ab * (1.0 + (adf / ab).powi(2)).sqrt()
    } else {
        ab * 2.0_f64.sqrt()
    };

    let (rt1, rt2, sgn1) = if sm < 0.0 {
        let rt1 = 0.5 * (sm - rt);

        (rt1, acmx / rt1 * acmn - b / rt1 * b, -1)
    } else if sm > 0.0 {
        let rt1 = 0.5 * (sm + rt);

        (rt1, acmx / rt1 * acmn - b / rt1 * b, 1)
    } else {
        (0.5 * rt, -0.5 * rt, 1)
    };

    let (cs, sgn2) = if df >= 0.0 {
        (df + rt, 1)
    } else {
        (df - rt, -1)
    };

    let (cs1, sn1) = if cs.abs() > ab {
        let ct = -tb / cs;
        let sn1 = 1.0 / (1.0 + ct * ct).sqrt();

        (ct * sn1, sn1)
    } else if ab == 0.0 {
        (1.0, 0.0)
    } else {
        let tn = -cs / tb;
        let cs1 = 1.0 / (1.0 + tn * tn).sqrt();

        (cs1, tn * cs1)
    };

    if sgn1 == sgn2 {
        (rt1, rt2, -sn1, cs1)
    } else {
        (rt1, rt2, cs1, sn1)
    }
}

/// The lower triangular factor of a two-by-two symmetric matrix, or `None` when
/// the matrix is not positive definite. The arithmetic is LAPACK's own: `l11`
/// first, then `l21 = a21 / l11`, then what is left of `a22`.
fn cholesky([[a11, _], [a21, a22]]: &[[f64; 2]; 2]) -> Option<(f64, f64, f64)> {
    if *a11 <= 0.0 {
        return None;
    }

    let l11 = a11.sqrt();
    let l21 = a21 / l11;
    let rest = a22 - l21 * l21;

    if rest <= 0.0 {
        return None;
    }

    Some((l11, l21, rest.sqrt()))
}

fn transpose2([[a, b], [c, d]]: &[[f64; 2]; 2]) -> [[f64; 2]; 2] {
    [[*a, *c], [*b, *d]]
}

fn multiply2(left: &[[f64; 2]; 2], right: &[[f64; 2]; 2]) -> [[f64; 2]; 2] {
    let columns = transpose2(right);

    [
        [dot2(&left[0], &columns[0]), dot2(&left[0], &columns[1])],
        [dot2(&left[1], &columns[0]), dot2(&left[1], &columns[1])],
    ]
}

fn dot2(left: &[f64], right: &[f64]) -> f64 {
    left[0] * right[0] + left[1] * right[1]
}

/// The eigenvalues and eigenvectors of a real symmetric matrix, ascending.
///
/// Jacobi rotations: each pass zeroes the largest off-diagonal entry by turning
/// the matrix in its plane, and the turning is accumulated into the identity to
/// leave the eigenvectors as its columns. `LinearAlgebra.symmetric_eigen/1` is
/// this loop, and the sweep order — the pairs, the rounds, the tolerance of
/// `1e-14` times the matrix's largest entry — is its own.
fn symmetric_eigen(matrix: &[Vec<f64>]) -> Vec<(f64, Vec<f64>)> {
    let count = matrix.len();
    let mut values: Vec<Vec<f64>> = matrix.to_vec();
    let mut vectors: Vec<Vec<f64>> = (0..count)
        .map(|row| {
            (0..count)
                .map(|column| if row == column { 1.0 } else { 0.0 })
                .collect()
        })
        .collect();

    let tolerance = eigen_tolerance(matrix);
    let mut round = 0;

    while round < MAX_SWEEPS && largest_off_diagonal(&values, count) > tolerance {
        for first in 0..count {
            for second in (first + 1)..count {
                rotate(&mut values, &mut vectors, first, second, count);
            }
        }

        round += 1;
    }

    let mut eigenpairs: Vec<(f64, Vec<f64>)> = (0..count)
        .map(|index| {
            (
                values[index][index] * 1.0,
                (0..count).map(|row| vectors[row][index]).collect(),
            )
        })
        .collect();

    // A stable sort by value, as `Enum.sort_by(&elem(&1, 0))` is.
    eigenpairs.sort_by(|left, right| {
        left.0
            .partial_cmp(&right.0)
            .unwrap_or(std::cmp::Ordering::Equal)
    });

    eigenpairs
}

/// How small an off-diagonal entry counts as zero, relative to the matrix's own
/// size.
fn eigen_tolerance(matrix: &[Vec<f64>]) -> f64 {
    let largest = matrix
        .iter()
        .flat_map(|row| row.iter())
        .fold(0.0_f64, |largest, value| largest.max(value.abs()));

    1.0e-14 * largest
}

const MAX_SWEEPS: usize = 64;

fn largest_off_diagonal(matrix: &[Vec<f64>], count: usize) -> f64 {
    (0..count).fold(0.0_f64, |largest, row| {
        ((row + 1)..count).fold(largest, |largest, column| {
            largest.max(matrix[row][column].abs())
        })
    })
}

/// One Jacobi rotation in the plane of `first` and `second`.
fn rotate(
    matrix: &mut [Vec<f64>],
    vectors: &mut [Vec<f64>],
    first: usize,
    second: usize,
    count: usize,
) {
    let off_diagonal = matrix[first][second];

    if off_diagonal == 0.0 {
        return;
    }

    let diagonal_first = matrix[first][first];
    let diagonal_second = matrix[second][second];
    let (sine, cosine) = rotation(off_diagonal, diagonal_first, diagonal_second);

    for index in 0..count {
        if index != first && index != second {
            let to_first = matrix[index][first];
            let to_second = matrix[index][second];
            let turned_first = cosine * to_first - sine * to_second;
            let turned_second = sine * to_first + cosine * to_second;

            matrix[index][first] = turned_first;
            matrix[first][index] = turned_first;
            matrix[index][second] = turned_second;
            matrix[second][index] = turned_second;
        }
    }

    let tangent = sine / cosine;

    matrix[first][first] = diagonal_first - tangent * off_diagonal;
    matrix[second][second] = diagonal_second + tangent * off_diagonal;
    matrix[first][second] = 0.0;
    matrix[second][first] = 0.0;

    for index in 0..count {
        let to_first = vectors[index][first];
        let to_second = vectors[index][second];

        vectors[index][first] = cosine * to_first - sine * to_second;
        vectors[index][second] = sine * to_first + cosine * to_second;
    }
}

/// The turn that zeroes `|off|`: `t = tan θ` is the smaller root of
/// `t² + 2τt − 1 = 0` with `τ = (b − a) / (2·off)`, which keeps the rotation
/// within an eighth of a turn.
fn rotation(off_diagonal: f64, first: f64, second: f64) -> (f64, f64) {
    let tau = (second - first) / (2.0 * off_diagonal);

    let tangent = if tau >= 0.0 {
        1.0 / (tau + (1.0 + tau * tau).sqrt())
    } else {
        -1.0 / (-tau + (1.0 + tau * tau).sqrt())
    };

    let cosine = 1.0 / (1.0 + tangent * tangent).sqrt();

    (tangent * cosine, cosine)
}

/// The vector `x` that solves `matrix · x = vector`, or `None` when the matrix
/// has no solution to give.
///
/// Gaussian elimination with partial pivoting, with the reference's tolerance:
/// a pivot smaller than a billionth of the largest entry is a matrix that is
/// singular, and `None` is answered rather than a row of NaN.
fn solve(matrix: &[Vec<f64>], vector: &[f64]) -> Option<Vec<f64>> {
    let count = vector.len();

    if matrix.len() != count {
        return None;
    }

    let mut rows: Vec<Vec<f64>> = matrix
        .iter()
        .enumerate()
        .map(|(index, row)| {
            let mut augmented = row.clone();
            augmented.push(vector[index]);

            augmented
        })
        .collect();

    let tolerance = {
        let largest = rows
            .iter()
            .flat_map(|row| row.iter())
            .fold(0.0_f64, |largest, value| largest.max(value.abs()));

        1.0e-12 * largest.max(1.0)
    };

    for column in 0..count {
        let mut pivot = column;

        for candidate in (column + 1)..count {
            if rows[candidate][column].abs() > rows[pivot][column].abs() {
                pivot = candidate;
            }
        }

        if rows[pivot][column].abs() <= tolerance {
            return None;
        }

        rows.swap(column, pivot);

        let pivot_row = rows[column].clone();

        for row in rows.iter_mut().skip(column + 1) {
            let factor = row[column] / pivot_row[column];

            for (value, pivot_value) in row.iter_mut().zip(pivot_row.iter()) {
                *value -= factor * pivot_value;
            }
        }
    }

    let mut solved = vec![0.0; count];

    for index in (0..count).rev() {
        let mut known = 0.0;

        for column in (index + 1)..count {
            known += rows[index][column] * solved[column];
        }

        solved[index] = (rows[index][count] - known) / rows[index][index];
    }

    Some(solved)
}

fn dot3(left: &[f64; 3], right: &[f64; 3]) -> f64 {
    left[0] * right[0] + left[1] * right[1] + left[2] * right[2]
}

fn cross3(left: &[f64; 3], right: &[f64; 3]) -> [f64; 3] {
    [
        left[1] * right[2] - left[2] * right[1],
        left[2] * right[0] - left[0] * right[2],
        left[0] * right[1] - left[1] * right[0],
    ]
}

fn add3(left: &[f64; 3], right: &[f64; 3]) -> [f64; 3] {
    [left[0] + right[0], left[1] + right[1], left[2] + right[2]]
}

fn scale3(vector: &[f64; 3], factor: f64) -> [f64; 3] {
    [vector[0] * factor, vector[1] * factor, vector[2] * factor]
}

/// A unit vector, or `None` for one too short to have a direction — where the
/// reference raises, because a patch that reaches a direction of no length has no
/// surface at that pixel and the answer is "undefined", not a crash.
fn normalise3(vector: [f64; 3]) -> Option<[f64; 3]> {
    let length = (vector[0] * vector[0] + vector[1] * vector[1] + vector[2] * vector[2]).sqrt();

    if length < 1.0e-6 {
        None
    } else {
        Some([vector[0] / length, vector[1] / length, vector[2] / length])
    }
}

/// A column of f64 bytes as Elixir values, `nil` where a value is a NaN.
///
/// The same answer the Elixir decoder gives (`MatcherNif.decode_reference/1`),
/// done once instead of once per value: the column is read as f64s, its NaN test
/// is the float's own, and what crosses back is the list of answers. The Elixir
/// path pays a sub-binary, two 32-bit reads and a function call per value, which
/// measured 7.7 words a value and about a fifth of a model step.
///
/// `MatcherNif.decode_native/1` is the Elixir name this answers to.
#[rustler::nif]
fn decode_native(column: Binary) -> Vec<Option<f64>> {
    column
        .chunks_exact(8)
        .map(|window| {
            let bytes: [u8; 8] = window.try_into().unwrap_or([0; 8]);
            let value = f64::from_le_bytes(bytes);

            if value.is_nan() {
                None
            } else {
                Some(value)
            }
        })
        .collect()
}

/// A depth image becomes the points a sensor module reads, pixel by pixel.
///
/// Every step of every experiment that unprojects a depth image pays this loop:
/// a ray through each pixel times its depth, into the world through the
/// camera's frame, with the on-surface mask beside it. In Elixir each pixel is
/// a `[x, y, z, mask]` list and a handful of calls, and the image has thousands
/// of them, twice a step — measured at 4.2 ms and 383 k words on one 64×64 pair
/// on a quiet Mac.
///
/// The mask *rule* is decided in Elixir, because it is a threshold over the
/// image (`DepthTo3DLocations` reads the depths' histogram once); this takes the
/// rule's answer and applies it per pixel.
///
/// * `depth` — the image, row by row, in metres.
/// * `semantic` — the on-object mask, the same shape; a pixel is on the object
///   where its value is above zero.
/// * `fx`, `fy` — the camera's half-extents at unit distance, already divided by
///   the zoom.
/// * `frame` — 12 numbers when the points are wanted in the world: the
///   rotation's three rows and then the position; `nil` keeps them in the
///   sensor's own frame.
/// * `all_points` — keep every pixel of `semantic_3d` rather than only the ones
///   on the surface, which is what a sensor module reads when it wants the whole
///   image.
/// * `rule` — `{0, _, _}` is the semantic sensor's own mask, `{1, _, _}` is
///   "nothing in view is nearer than a metre" (no pixel is on the surface), and
///   `{2, threshold, flip?}` keeps the pixels on the near side of `threshold`
///   (`flip?` says the middle of the view is on the far one).
///
/// The answer is `{tagged, sensor}`: the rows `semantic_3d` keeps, and the rows
/// `sensor_frame_data` keeps (`nil` unless `all_points`).
///
/// This is `DepthTo3DLocations`' own walk — `place_pixel/6` with `place_in/5`,
/// `across/2`, `down/2` and `mask_value/3` — with the same operations in the
/// same order, so a parity test can hold the two answers equal rather than
/// close.
#[rustler::nif]
fn depth_to_3d(
    depth: Vec<Vec<f64>>,
    semantic: Vec<Vec<f64>>,
    fx: f64,
    fy: f64,
    frame: Option<Vec<f64>>,
    all_points: bool,
    rule: (u32, f64, bool),
) -> (Vec<Vec<f64>>, Option<Vec<Vec<f64>>>) {
    let height = depth.len();
    let width = depth.first().map_or(0, |row| row.len());

    // One ray a column and one a row, as `across/2` and `down/2` compute them.
    let across: Vec<f64> = (0..width).map(|column| grid(column, width) * fx).collect();
    let down: Vec<f64> = (0..height).map(|row| -grid(row, height) * fy).collect();

    let mut tagged = Vec::with_capacity(height * width);
    let mut sensor = if all_points {
        Some(Vec::with_capacity(height * width))
    } else {
        None
    };

    for (row, depth_row) in depth.iter().enumerate().take(semantic.len()) {
        let semantic_row = &semantic[row];

        for (column, &pixel) in depth_row.iter().enumerate().take(semantic_row.len()) {
            let x = across[column] * pixel;
            let y = down[row] * pixel;
            let z = -pixel;
            let on_object = semantic_row[column];
            let on_surface = mask_value(rule, pixel, on_object);
            let placed = place_in(frame.as_deref(), x, y, z, on_surface);

            if all_points || on_surface != 0.0 {
                tagged.push(placed);
            }

            if let Some(rows) = sensor.as_mut() {
                rows.push(vec![x, y, z, on_surface]);
            }
        }
    }

    (tagged, sensor)
}

/// `DepthTo3DLocations`' normalised grid: the edges of the image, not its pixel
/// centres, and nothing to spread over a one-pixel axis.
fn grid(index: usize, count: usize) -> f64 {
    if count == 1 {
        0.0
    } else {
        -1.0 + 2.0 * (index as f64) / ((count - 1) as f64)
    }
}

/// The rule's answer for one pixel, as `mask_value/3` gives it.
fn mask_value(rule: (u32, f64, bool), pixel: f64, on_object: f64) -> f64 {
    match rule {
        (0, _, _) => on_object,
        (1, _, _) => 0.0,
        (2, threshold, flip) => {
            let on_surface = if flip {
                pixel > threshold
            } else {
                pixel < threshold
            };

            if on_surface && on_object > 0.0 {
                on_object
            } else {
                0.0
            }
        }
        _ => 0.0,
    }
}

/// A pixel's place, in the world when a frame is given.
fn place_in(frame: Option<&[f64]>, x: f64, y: f64, z: f64, on_surface: f64) -> Vec<f64> {
    match frame {
        None => vec![x, y, z, on_surface],
        Some([a1, a2, a3, b1, b2, b3, c1, c2, c3, x0, y0, z0]) => vec![
            a1 * x + a2 * y + a3 * z + x0,
            b1 * x + b2 * y + b3 * z + y0,
            c1 * x + c2 * y + c3 * z + z0,
            on_surface,
        ],
        Some(_) => vec![x, y, z, on_surface],
    }
}

rustler::init!("Elixir.ExTbpMonty.Core.MatcherNif");
