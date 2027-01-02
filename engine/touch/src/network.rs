//! The network that reads a swipe: for each stretch of the path, which key the finger meant
//! there, if any. It knows keys by where they are, not by name, and no words.
//!
//! The network is the KeyVox swipe encoder (MIT licence, `THIRD_PARTY_LICENSES.md`): five
//! gated, dilated convolution blocks over the path's points, then a plane wave basis that turns
//! each frame into a likelihood for any point of the keyboard. This module is its forward pass,
//! written from the format's description.

use std::f32::consts::PI;
use std::ops::Range;

use crate::geometry::Point;
use crate::keyboard::UNIT_COUNT;

/// Why a network file cannot be used.
#[derive(Debug, thiserror::Error, PartialEq, Eq)]
pub enum NetworkError {
    /// Not a network file, or one of another version.
    #[error("not a swipe network file of a known version")]
    UnknownFormat,
    /// The file ends early or holds more than it declares.
    #[error("the swipe network file is {0}")]
    WrongLength(&'static str),
    /// A tensor the network needs is absent or has another shape.
    #[error("the swipe network file has no usable tensor `{0}`")]
    BadTensor(String),
}

/// How likely every frame of a path means each key, or none: plain probabilities.
#[derive(Clone, Debug, PartialEq)]
pub struct Emissions {
    frames: usize,
    /// By unit, then by frame; 0 for a unit the keyboard has no key for.
    keys: Vec<f32>,
    /// By frame: no (new) key is meant.
    blanks: Vec<f32>,
    /// The frame each touch of the finger begins at.
    touches: Vec<usize>,
}

impl Emissions {
    /// The emissions of `frames` frames of one touch: `keys` by unit, then by frame.
    pub(crate) fn new(frames: usize, keys: Vec<f32>, blanks: Vec<f32>) -> Self {
        assert_eq!((keys.len(), blanks.len()), (UNIT_COUNT * frames, frames));
        Self {
            frames,
            keys,
            blanks,
            touches: vec![0],
        }
    }

    /// These frames, and behind them those of the same finger's next touch.
    pub(crate) fn then(&self, next: &Self) -> Self {
        let keys = (0..UNIT_COUNT as u8).flat_map(|unit| [self.key(unit), next.key(unit)].concat());
        Self {
            frames: self.frames + next.frames,
            keys: keys.collect(),
            blanks: [self.blanks(), next.blanks()].concat(),
            touches: self
                .touches
                .iter()
                .copied()
                .chain(next.touches.iter().map(|start| self.frames + start))
                .collect(),
        }
    }

    /// The frames of each touch.
    pub(crate) fn touches(&self) -> impl Iterator<Item = Range<usize>> + '_ {
        let ends = self.touches[1..].iter().copied().chain([self.frames]);
        self.touches
            .iter()
            .zip(ends)
            .map(|(&start, end)| start..end)
    }

    /// Number of frames.
    pub fn frames(&self) -> usize {
        self.frames
    }

    /// By frame, the probability that `unit`'s key is meant.
    pub fn key(&self, unit: u8) -> &[f32] {
        &self.keys[usize::from(unit) * self.frames..][..self.frames]
    }

    /// By frame, the probability that no new key is meant.
    pub fn blanks(&self) -> &[f32] {
        &self.blanks
    }
}

/// A path as the network read it: how much of every wave across the keyboard each frame has, and
/// how likely it means a key at all. A key's score is the sum of the waves at its centre, so what
/// was read once tells of any keys.
pub struct Waves {
    /// Waves across and down.
    count: usize,
    /// By wave, then by frame.
    coefficients: Vec<f32>,
    /// By frame.
    gates: Vec<f32>,
}

impl Waves {
    /// How likely every frame means each of `keys`, whose centres are shares of the box around the
    /// letter keys (`Keyboard::share`).
    pub fn emissions(&self, keys: &[(u8, Point)]) -> Emissions {
        let frames = self.gates.len();
        let mut basis = Vec::with_capacity(keys.len() * self.count * self.count);
        for (_, centre) in keys {
            for across in 0..self.count {
                let across = (PI * across as f32 * centre.x).cos();
                basis.extend(
                    (0..self.count).map(|down| across * (PI * down as f32 * centre.y).cos()),
                );
            }
        }
        let basis = Matrix {
            rows: keys.len(),
            columns: self.count * self.count,
            values: basis,
        };
        let mut scores = vec![0.0; basis.rows * frames];
        multiply_add(&basis, &self.coefficients, &mut scores, frames);

        let mut meant_keys = vec![0.0; UNIT_COUNT * frames];
        let mut blanks = Vec::with_capacity(frames);
        for (frame, &gate) in self.gates.iter().enumerate() {
            let meant = sigmoid(gate);
            let of_key = |key: usize| scores[key * frames + frame];
            let highest = (0..keys.len())
                .map(of_key)
                .fold(f32::NEG_INFINITY, f32::max);
            let total: f32 = (0..keys.len())
                .map(|key| (of_key(key) - highest).exp())
                .sum();
            for (key, &(unit, _)) in keys.iter().enumerate() {
                meant_keys[usize::from(unit) * frames + frame] =
                    (of_key(key) - highest).exp() / total * meant;
            }
            blanks.push(sigmoid(-gate));
        }
        Emissions::new(frames, meant_keys, blanks)
    }
}

/// Channels the path is read as: position, velocity, acceleration, speed, curvature.
const INPUTS: usize = 8;
const MAGIC: &[u8] = b"KVSW";
const VERSION: u32 = 1;

/// A weight matrix, `rows` by `columns`.
struct Matrix {
    rows: usize,
    columns: usize,
    values: Vec<f32>,
}

/// A linear map over channels, applied to every time step alike.
struct Dense {
    weights: Matrix,
    bias: Vec<f32>,
}

impl Dense {
    /// The map of `input` (`columns` channels of `steps` values each).
    fn apply(&self, input: &[f32], steps: usize) -> Vec<f32> {
        let mut output = Vec::with_capacity(self.bias.len() * steps);
        for &bias in &self.bias {
            output.extend(std::iter::repeat_n(bias, steps));
        }
        multiply_add(&self.weights, input, &mut output, steps);
        output
    }
}

/// `output[row] += sum(weights[row][column] * input[column])`, four input channels at a time:
/// the inner loop runs over the time steps, which the compiler turns into vector instructions.
fn multiply_add(weights: &Matrix, input: &[f32], output: &mut [f32], steps: usize) {
    for (row, out) in weights
        .values
        .chunks_exact(weights.columns)
        .zip(output.chunks_exact_mut(steps))
    {
        let (groups, single) = row.as_chunks::<4>();
        let (grouped, rest) = input.split_at(4 * groups.len() * steps);
        for (w, x) in groups.iter().zip(grouped.chunks_exact(4 * steps)) {
            let (a, rest) = x.split_at(steps);
            let (b, rest) = rest.split_at(steps);
            let (c, d) = rest.split_at(steps);
            for ((((o, a), b), c), d) in out.iter_mut().zip(a).zip(b).zip(c).zip(d) {
                *o += w[0] * a + w[1] * b + w[2] * c + w[3] * d;
            }
        }
        for (w, x) in single.iter().zip(rest.chunks_exact(steps)) {
            for (o, x) in out.iter_mut().zip(x) {
                *o += w * x;
            }
        }
    }
}

/// One block: a dilated convolution in each channel, a gated mix across channels, and a squeeze
/// that weighs each channel by its mean, added to what came in.
struct Block {
    dilation: usize,
    /// By channel, the kernel over time.
    kernel: Matrix,
    kernel_bias: Vec<f32>,
    expand: Dense,
    response_scale: Vec<f32>,
    response_shift: Vec<f32>,
    project: Dense,
    squeeze: Dense,
    excite: Dense,
}

impl Block {
    fn apply(&self, signal: &mut [f32], steps: usize) {
        let taps = self.kernel.columns;
        let reach = self.dilation * (taps - 1) / 2;
        let mut local = Vec::with_capacity(signal.len());
        for (channel, (kernel, &bias)) in signal
            .chunks_exact(steps)
            .zip(self.kernel.values.chunks_exact(taps).zip(&self.kernel_bias))
        {
            let start = local.len();
            local.resize(start + steps, bias);
            let out = &mut local[start..];
            for (tap, &weight) in kernel.iter().enumerate() {
                // Output step `i` reads input step `i + tap * dilation - reach`, where there is one.
                let ahead = tap * self.dilation;
                let (from, to) = (
                    reach.saturating_sub(ahead),
                    (steps + reach).saturating_sub(ahead).min(steps),
                );
                if from < to {
                    let input = &channel[from + ahead - reach..to + ahead - reach];
                    for (o, x) in out[from..to].iter_mut().zip(input) {
                        *o += weight * x;
                    }
                }
            }
        }

        let mut wide = self.expand.apply(&local, steps);
        let (values, gates) = wide.split_at_mut(self.project.weights.columns * steps);
        for (value, &gate) in values.iter_mut().zip(gates.iter()) {
            *value *= sigmoid(gate);
        }
        // Each channel against the others: its energy over the mean energy.
        let energy: Vec<f32> = values
            .chunks_exact(steps)
            .map(|channel| channel.iter().map(|v| v * v).sum::<f32>().sqrt())
            .collect();
        let mean = energy.iter().sum::<f32>() / energy.len() as f32 + 1e-6;
        for (channel, ((energy, scale), shift)) in values.chunks_exact_mut(steps).zip(
            energy
                .iter()
                .zip(&self.response_scale)
                .zip(&self.response_shift),
        ) {
            let gain = scale * energy / mean + 1.0;
            for value in channel {
                *value = *value * gain + shift;
            }
        }

        let mixed = self.project.apply(values, steps);
        let means: Vec<f32> = mixed
            .chunks_exact(steps)
            .map(|channel| channel.iter().sum::<f32>() / steps as f32)
            .collect();
        let mut squeezed = self.squeeze.apply(&means, 1);
        for value in &mut squeezed {
            *value = value.max(0.0);
        }
        let weights = self.excite.apply(&squeezed, 1);
        for ((channel, mixed), weight) in signal
            .chunks_exact_mut(steps)
            .zip(mixed.chunks_exact(steps))
            .zip(weights)
        {
            let weight = sigmoid(weight);
            for (s, m) in channel.iter_mut().zip(mixed) {
                *s += m * weight;
            }
        }
    }
}

/// A loaded network.
pub struct Network {
    /// Points a path is read as, spaced evenly in time.
    points: usize,
    input_scale: Vec<f32>,
    input_shift: Vec<f32>,
    /// Over the eight inputs at the steps around each step.
    stem: Dense,
    stem_taps: usize,
    blocks: Vec<Block>,
    /// Over pairs of steps: one frame each.
    adapter: Dense,
    coefficients: Dense,
    gate: Dense,
    /// Waves across and down that the coefficients weigh.
    waves: usize,
}

impl Network {
    /// Points [`Self::read`] wants.
    pub fn points(&self) -> usize {
        self.points
    }

    /// The network in the bytes of its file.
    pub fn from_bytes(bytes: &[u8]) -> Result<Self, NetworkError> {
        let file = File::open(bytes)?;
        let &[points, width, _, kernel, head, waves, block_count, ref dilations @ ..] =
            &file.shape[..]
        else {
            return Err(NetworkError::UnknownFormat);
        };
        let usable = (2..=1024).contains(&points)
            && points % 2 == 0
            && (1..=4096).contains(&width)
            && (1..=4096).contains(&head)
            && (1..=31).contains(&kernel)
            && kernel % 2 == 1
            && (1..=32).contains(&waves)
            && (1..=32).contains(&block_count)
            && dilations.len() == block_count
            && dilations.iter().all(|dilation| (1..=64).contains(dilation));
        if !usable {
            return Err(NetworkError::UnknownFormat);
        }
        let blocks = dilations
            .iter()
            .enumerate()
            .map(|(index, &dilation)| {
                let name = |part: &str| format!("block{index}.{part}");
                let expand = file.dense(&name("expand"), None, width)?;
                let half = expand.bias.len() / 2;
                if half == 0 || expand.bias.len() % 2 != 0 {
                    return Err(NetworkError::BadTensor(name("expand.weight")));
                }
                let squeeze = file.dense(&name("excite.reduce"), None, width)?;
                let squeezed = squeeze.bias.len();
                Ok(Block {
                    dilation,
                    kernel: file.matrix(&name("depthwise.weight"), Some(width), kernel)?,
                    kernel_bias: file.vector(&name("depthwise.bias"), width)?,
                    expand,
                    response_scale: file.vector(&name("response.gamma"), half)?,
                    response_shift: file.vector(&name("response.beta"), half)?,
                    project: file.dense(&name("project"), Some(width), half)?,
                    squeeze,
                    excite: file.dense(&name("excite.expand"), Some(width), squeezed)?,
                })
            })
            .collect::<Result<_, _>>()?;
        Ok(Self {
            points,
            input_scale: file.vector("input.scale", INPUTS)?,
            input_shift: file.vector("input.shift", INPUTS)?,
            stem: file.dense("stem", Some(width), INPUTS * kernel)?,
            stem_taps: kernel,
            blocks,
            adapter: file.dense("adapter", Some(head), 2 * width)?,
            coefficients: file.dense("coefficients", Some(waves * waves), head)?,
            gate: file.dense("gate", Some(1), head)?,
            waves,
        })
    }

    /// Reads a path: [`Self::points`] positions spaced evenly in time, as shares of the box around
    /// the letter keys (`Keyboard::share`).
    pub fn read(&self, path: &[Point]) -> Waves {
        assert_eq!(path.len(), self.points, "a path of {} points", self.points);
        let steps = self.points;
        let mut signal = self.stem.apply(&self.stacked(&self.inputs(path)), steps);
        signal
            .iter_mut()
            .for_each(|value| *value = hard_swish(*value));
        for block in &self.blocks {
            block.apply(&mut signal, steps);
        }

        let frames = steps / 2;
        let mut pairs = vec![0.0; signal.len()];
        for (pair, channel) in pairs
            .chunks_exact_mut(2 * frames)
            .zip(signal.chunks_exact(steps))
        {
            let (even, odd) = pair.split_at_mut(frames);
            for ((even, odd), two) in even.iter_mut().zip(odd).zip(channel.as_chunks().0) {
                [*even, *odd] = *two;
            }
        }
        let mut head = self.adapter.apply(&pairs, frames);
        head.iter_mut()
            .for_each(|value| *value = hard_swish(*value));
        let coefficients = self.coefficients.apply(&head, frames);
        let gates = self.gate.apply(&head, frames);

        Waves {
            count: self.waves,
            coefficients,
            gates,
        }
    }

    /// The path as the network's input channels: each point with its motion, smoothed over the
    /// seven points around it (Savitzky-Golay filters of the second order).
    fn inputs(&self, path: &[Point]) -> Vec<f32> {
        const VELOCITY: [f32; 7] = [-3.0, -2.0, -1.0, 0.0, 1.0, 2.0, 3.0];
        const ACCELERATION: [f32; 7] = [5.0, 0.0, -3.0, -4.0, -3.0, 0.0, 5.0];
        let steps = path.len();
        let mut inputs = vec![0.0; INPUTS * steps];
        for (step, point) in path.iter().enumerate() {
            let (mut velocity, mut acceleration) = (Point::default(), Point::default());
            for tap in 0..7 {
                let at = path[(step + tap).saturating_sub(3).min(steps - 1)];
                velocity.x += VELOCITY[tap] / 28.0 * at.x;
                velocity.y += VELOCITY[tap] / 28.0 * at.y;
                acceleration.x += ACCELERATION[tap] / 42.0 * at.x;
                acceleration.y += ACCELERATION[tap] / 42.0 * at.y;
            }
            let speed = velocity.x * velocity.x + velocity.y * velocity.y;
            let turn = velocity.x * acceleration.y - velocity.y * acceleration.x;
            let values = [
                point.x,
                point.y,
                velocity.x,
                velocity.y,
                acceleration.x,
                acceleration.y,
                speed.sqrt(),
                (turn / (speed + 1e-6)).clamp(-2.0, 2.0),
            ];
            for (input, value) in values.into_iter().enumerate() {
                inputs[input * steps + step] =
                    value * self.input_scale[input] + self.input_shift[input];
            }
        }
        inputs
    }

    /// Every input at every step of the stem's window, zeros beyond the ends.
    fn stacked(&self, inputs: &[f32]) -> Vec<f32> {
        let (steps, taps) = (self.points, self.stem_taps);
        let reach = taps / 2;
        let mut stacked = vec![0.0; inputs.len() * taps];
        for (window, input) in stacked
            .chunks_exact_mut(taps * steps)
            .zip(inputs.chunks_exact(steps))
        {
            for (tap, out) in window.chunks_exact_mut(steps).enumerate() {
                let (from, to) = (reach.saturating_sub(tap), (steps + reach - tap).min(steps));
                if from < to {
                    out[from..to].copy_from_slice(&input[from + tap - reach..to + tap - reach]);
                }
            }
        }
        stacked
    }
}

fn sigmoid(x: f32) -> f32 {
    1.0 / (1.0 + (-x).exp())
}

fn hard_swish(x: f32) -> f32 {
    x * (x + 3.0).clamp(0.0, 6.0) / 6.0
}

/// A network file: a head (shape of the network, name and shape of every tensor), then the
/// tensors' values as half-precision numbers in the same order. Everything little-endian.
struct File<'a> {
    shape: Vec<usize>,
    tensors: Vec<Tensor>,
    values: &'a [u8],
}

struct Tensor {
    name: String,
    shape: Vec<usize>,
    /// Where its values are, in bytes.
    range: Range<usize>,
}

impl<'a> File<'a> {
    fn open(bytes: &'a [u8]) -> Result<Self, NetworkError> {
        let short = || NetworkError::WrongLength("cut short");
        let mut head = Head { rest: bytes };
        if head.take(MAGIC.len()) != Some(MAGIC) || head.number() != Some(VERSION) {
            return Err(NetworkError::UnknownFormat);
        }
        let shape = head.numbers().ok_or_else(short)?;
        let count = head.number().ok_or_else(short)?;
        let (mut tensors, mut end) = (Vec::new(), 0usize);
        for _ in 0..count {
            let name_length = head.take(2).ok_or_else(short)?;
            let name = head.take(usize::from(u16::from_le_bytes([
                name_length[0],
                name_length[1],
            ])));
            let name = String::from_utf8_lossy(name.ok_or_else(short)?).into_owned();
            let rank = head.take(1).ok_or_else(short)?[0];
            let shape: Vec<usize> = (0..rank)
                .map(|_| head.number().map(|n| n as usize))
                .collect::<Option<_>>()
                .ok_or_else(short)?;
            let start = end;
            end = shape
                .iter()
                .try_fold(2usize, |size, &n| size.checked_mul(n))
                .and_then(|size| start.checked_add(size))
                .ok_or_else(short)?;
            tensors.push(Tensor {
                name,
                shape,
                range: start..end,
            });
        }
        match head.rest.len().cmp(&end) {
            std::cmp::Ordering::Less => Err(short()),
            std::cmp::Ordering::Greater => Err(NetworkError::WrongLength("longer than it says")),
            std::cmp::Ordering::Equal => Ok(Self {
                shape,
                tensors,
                values: head.rest,
            }),
        }
    }

    fn tensor(
        &self,
        name: &str,
        fits: impl Fn(&[usize]) -> bool,
    ) -> Result<(&Tensor, Vec<f32>), NetworkError> {
        let tensor = self
            .tensors
            .iter()
            .find(|tensor| tensor.name == name && fits(&tensor.shape))
            .ok_or_else(|| NetworkError::BadTensor(name.to_owned()))?;
        let values = self.values[tensor.range.clone()]
            .as_chunks()
            .0
            .iter()
            .map(|&half| from_half(u16::from_le_bytes(half)))
            .collect();
        Ok((tensor, values))
    }

    fn vector(&self, name: &str, length: usize) -> Result<Vec<f32>, NetworkError> {
        Ok(self.tensor(name, |shape| shape == [length])?.1)
    }

    /// A matrix of `columns` columns, and of `rows` rows where that is known. Dimensions after the
    /// first make up the columns.
    fn matrix(
        &self,
        name: &str,
        rows: Option<usize>,
        columns: usize,
    ) -> Result<Matrix, NetworkError> {
        let fits = |shape: &[usize]| {
            let [height, width @ ..] = shape else {
                return false;
            };
            columns > 0
                && width.iter().product::<usize>() == columns
                && rows.is_none_or(|rows| *height == rows)
        };
        let (tensor, values) = self.tensor(name, fits)?;
        Ok(Matrix {
            rows: tensor.shape[0],
            columns,
            values,
        })
    }

    fn dense(
        &self,
        name: &str,
        rows: Option<usize>,
        columns: usize,
    ) -> Result<Dense, NetworkError> {
        let weights = self.matrix(&format!("{name}.weight"), rows, columns)?;
        let bias = self.vector(&format!("{name}.bias"), weights.rows)?;
        Ok(Dense { weights, bias })
    }
}

struct Head<'a> {
    rest: &'a [u8],
}

impl<'a> Head<'a> {
    fn take(&mut self, count: usize) -> Option<&'a [u8]> {
        let (taken, rest) = self.rest.split_at_checked(count)?;
        self.rest = rest;
        Some(taken)
    }

    fn number(&mut self) -> Option<u32> {
        self.take(4)
            .map(|four| u32::from_le_bytes([four[0], four[1], four[2], four[3]]))
    }

    fn numbers(&mut self) -> Option<Vec<usize>> {
        let count = self.number()?;
        (0..count)
            .map(|_| self.number().map(|n| n as usize))
            .collect()
    }
}

/// An IEEE half-precision number as `f32`. Infinity and NaN do not occur in a network.
fn from_half(half: u16) -> f32 {
    let sign = u32::from(half & 0x8000) << 16;
    let (exponent, fraction) = (u32::from(half >> 10 & 0x1F), u32::from(half & 0x3FF));
    if exponent == 0 {
        let value = fraction as f32 * 2f32.powi(-24);
        return if sign == 0 { value } else { -value };
    }
    f32::from_bits(sign | (exponent + 112) << 23 | fraction << 13)
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use crate::keyboard::tests::qwerty;

    /// The network iOS bundles.
    pub(crate) const SHIPPED: &str = concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../../ios/Sources/TaigiKeyboard/Input/SwipeTyping/swipe_network.kvsw"
    );

    pub(crate) fn shipped() -> Network {
        Network::from_bytes(&std::fs::read(SHIPPED).expect("the bundled network")).expect("usable")
    }

    /// Against a second implementation (numpy) of the same file format.
    #[test]
    fn the_shipped_network_reads_as_the_reference_does() {
        let network = shipped();
        let keyboard = qwerty();
        let keys: Vec<_> = keyboard
            .keys()
            .map(|(unit, centre)| (unit, keyboard.share(centre)))
            .collect();
        let reference = include_str!("../tests/fixtures/network_reference.txt");
        let mut lines = reference.lines().filter(|line| !line.starts_with('#'));
        let mut paths = 0;
        while let Some(line) = lines.next() {
            let mut fields = line.split(' ');
            assert_eq!(fields.next(), Some("path"));
            let word = fields.next().unwrap();
            let path: Vec<Point> = fields
                .map(|point| {
                    let (x, y) = point.split_once(',').unwrap();
                    Point {
                        x: x.parse().unwrap(),
                        y: y.parse().unwrap(),
                    }
                })
                .collect();
            let emissions = network.read(&path).emissions(&keys);
            for frame in 0..emissions.frames() {
                let expected: Vec<f32> = lines
                    .next()
                    .unwrap()
                    .split(' ')
                    .map(|value| value.parse().unwrap())
                    .collect();
                let of_keys = (0..26).map(|unit| emissions.key(unit)[frame]);
                let found = std::iter::once(emissions.blanks()[frame]).chain(of_keys);
                for (unit, (found, expected)) in found.zip(expected).enumerate() {
                    assert!(
                        (found - expected).abs() < 0.005,
                        "{word} {frame} {unit}: {found} {expected}"
                    );
                }
            }
            paths += 1;
        }
        assert_eq!(paths, 3);
    }

    /// The file of a network with two channels and one block: small enough to damage everywhere.
    fn tiny_file() -> Vec<u8> {
        let tensors: [(&str, &[u32]); 20] = [
            ("input.scale", &[8]),
            ("input.shift", &[8]),
            ("stem.weight", &[2, 8, 3]),
            ("stem.bias", &[2]),
            ("block0.depthwise.weight", &[2, 3]),
            ("block0.depthwise.bias", &[2]),
            ("block0.expand.weight", &[4, 2]),
            ("block0.expand.bias", &[4]),
            ("block0.response.gamma", &[2]),
            ("block0.response.beta", &[2]),
            ("block0.project.weight", &[2, 2]),
            ("block0.project.bias", &[2]),
            ("block0.excite.reduce.weight", &[1, 2]),
            ("block0.excite.reduce.bias", &[1]),
            ("block0.excite.expand.weight", &[2, 1]),
            ("block0.excite.expand.bias", &[2]),
            ("adapter.weight", &[2, 2, 2]),
            ("adapter.bias", &[2]),
            ("coefficients.weight", &[4, 2]),
            ("coefficients.bias", &[4]),
        ];
        let gate: [(&str, &[u32]); 2] = [("gate.weight", &[1, 2]), ("gate.bias", &[1])];
        let tensors: Vec<_> = tensors.into_iter().chain(gate).collect();
        let mut file = MAGIC.to_vec();
        let shape = [8, 2, 2, 3, 2, 2, 1, 1];
        for number in [VERSION, shape.len() as u32].into_iter().chain(shape) {
            file.extend(number.to_le_bytes());
        }
        file.extend((tensors.len() as u32).to_le_bytes());
        for (name, shape) in &tensors {
            file.extend((name.len() as u16).to_le_bytes());
            file.extend(name.as_bytes());
            file.push(shape.len() as u8);
            file.extend(shape.iter().flat_map(|number| number.to_le_bytes()));
        }
        let count: u32 = tensors
            .iter()
            .map(|(_, shape)| shape.iter().product::<u32>())
            .sum();
        // A half each.
        file.extend((0..count).flat_map(|_| 0x3800u16.to_le_bytes()));
        file
    }

    #[test]
    fn a_damaged_file_is_refused() {
        let whole = tiny_file();
        let error = |bytes: &[u8]| Network::from_bytes(bytes).err();
        assert_eq!(error(&whole), None);
        assert_eq!(error(b""), Some(NetworkError::UnknownFormat));
        assert_eq!(error(b"TKDB and more"), Some(NetworkError::UnknownFormat));
        for cut in 8..whole.len() {
            assert!(
                matches!(error(&whole[..cut]), Some(NetworkError::WrongLength(_))),
                "cut at {cut}"
            );
        }
        let longer = [&whole[..], &[0]].concat();
        assert!(matches!(error(&longer), Some(NetworkError::WrongLength(_))));
        let mut renamed = whole.clone();
        let stem = whole
            .windows(11)
            .position(|name| name == b"stem.weight")
            .unwrap();
        renamed[stem] = b'x';
        assert_eq!(
            error(&renamed),
            Some(NetworkError::BadTensor("stem.weight".to_owned()))
        );
    }

    #[test]
    fn no_damage_makes_it_panic() {
        let whole = tiny_file();
        let keys = [
            (0, Point { x: 0.1, y: 0.5 }),
            (25, Point { x: 0.9, y: 0.5 }),
        ];
        for at in 0..whole.len() {
            for value in [0, 1, 2, 7, 0x7F, 0xFF] {
                let mut odd = whole.clone();
                odd[at] = value;
                if let Ok(network) = Network::from_bytes(&odd) {
                    let path = vec![Point { x: 0.3, y: 0.3 }; network.points()];
                    assert_eq!(
                        network.read(&path).emissions(&keys).frames(),
                        network.points() / 2
                    );
                }
            }
        }
    }

    #[test]
    fn half_precision_numbers_are_exact() {
        for (half, value) in [
            (0x0000, 0.0),
            (0x3C00, 1.0),
            (0xC000, -2.0),
            (0x3555, 0.333_251_95),
            (0x7BFF, 65_504.0),
            (0x0400, 0.000_061_035_156),
            (0x0001, 0.000_000_059_604_645),
            (0x83FF, -0.000_060_975_55),
        ] {
            assert_eq!(from_half(half), value, "{half:#06x}");
        }
    }
}
