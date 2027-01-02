//! Where the letter keys are, and the units a swiped word is spelled with.

use unicode_normalization::char::{decompose_canonical, is_combining_mark};

use crate::geometry::Point;

/// Units a path is spelled with: the letters a-z, then [`O_DOT`].
pub const UNIT_COUNT: usize = 27;
/// POJ's `o͘`, typed `oo`: a key of its own on some layouts.
pub const O_DOT: u8 = 26;

/// The unit a key types: an ASCII letter in either case, or POJ's `o͘`.
pub fn unit_of_key(text: &str) -> Option<u8> {
    let mut letters = text.chars();
    let letter = letters.next()?;
    match (letter, letters.next(), letters.next()) {
        (_, None, _) => unit_of_letter(letter),
        ('o' | 'O', Some('\u{0358}'), None) => Some(O_DOT),
        _ => None,
    }
}

/// The unit of an ASCII letter in either case.
pub fn unit_of_letter(letter: char) -> Option<u8> {
    let lower = letter.to_ascii_lowercase();
    lower.is_ascii_lowercase().then(|| lower as u8 - b'a')
}

/// The letter on whose key `letter` is typed: an accented one on its plain one (`e` for `ë`), any
/// other on its own. None for an accent that stands by itself behind its letter.
pub(crate) fn plain_letter(letter: char) -> Option<char> {
    let mut plain = None;
    decompose_canonical(letter, |part| {
        if !is_combining_mark(part) {
            plain.get_or_insert(part);
        }
    });
    plain
}

/// One key as the platform lays it out, in the coordinates of the touches.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Key {
    /// What it types.
    pub unit: u8,
    /// Its left edge.
    pub x: f32,
    /// Its top edge.
    pub y: f32,
    /// The width of its touch area.
    pub width: f32,
    /// The height of its touch area.
    pub height: f32,
}

impl Key {
    fn is_usable(&self) -> bool {
        usize::from(self.unit) < UNIT_COUNT
            && self.x.is_finite()
            && self.y.is_finite()
            && self.width.is_finite()
            && self.height.is_finite()
            && self.width > 0.0
            && self.height > 0.0
    }
}

/// The letter keys of a layout. Distances here and in everything built on it are in key widths,
/// so nothing depends on the size of the keyboard.
#[derive(Clone, Debug)]
pub struct Keyboard {
    centres: [Option<Point>; UNIT_COUNT],
    /// Points of the touch coordinates in a key width.
    key_width: f32,
    /// The height of a key, in key widths.
    row_height: f32,
    /// The corner the letter keys begin at, in touch coordinates.
    origin: (f32, f32),
    /// The box around the letter keys, in key widths.
    width: f32,
    height: f32,
}

impl Keyboard {
    /// The keyboard of `keys`. None without a key of usable size.
    pub fn new(keys: &[Key]) -> Option<Self> {
        let keys: Vec<&Key> = keys.iter().filter(|key| key.is_usable()).collect();
        if keys.is_empty() {
            return None;
        }
        let middle = |size: fn(&Key) -> f32| {
            let mut sizes: Vec<f32> = keys.iter().map(|key| size(key)).collect();
            sizes.sort_unstable_by(f32::total_cmp);
            sizes[sizes.len() / 2]
        };
        let key_width = middle(|key| key.width);
        let lowest = |edge: fn(&Key) -> f32| {
            keys.iter()
                .map(|key| edge(key))
                .fold(f32::INFINITY, f32::min)
        };
        let highest = |edge: fn(&Key) -> f32| {
            keys.iter()
                .map(|key| edge(key))
                .fold(f32::NEG_INFINITY, f32::max)
        };
        let origin = (lowest(|key| key.x), lowest(|key| key.y));
        let mut keyboard = Self {
            centres: [None; UNIT_COUNT],
            key_width,
            row_height: middle(|key| key.height) / key_width,
            origin,
            width: (highest(|key| key.x + key.width) - origin.0) / key_width,
            height: (highest(|key| key.y + key.height) - origin.1) / key_width,
        };
        for key in keys {
            keyboard.centres[usize::from(key.unit)] =
                Some(keyboard.point(key.x + key.width / 2.0, key.y + key.height / 2.0));
        }
        Some(keyboard)
    }

    /// This keyboard with only the keys `of` tells, at the places it tells them.
    pub fn with_only(&self, of: &[Key]) -> Self {
        let mut keyboard = Self {
            centres: [None; UNIT_COUNT],
            ..self.clone()
        };
        for key in of.iter().filter(|key| key.is_usable()) {
            keyboard.centres[usize::from(key.unit)] =
                Some(keyboard.point(key.x + key.width / 2.0, key.y + key.height / 2.0));
        }
        keyboard
    }

    /// This keyboard with every key that `half` has where it has it.
    pub(crate) fn with_those_of(&self, half: &Self) -> Self {
        let mut keyboard = self.clone();
        for (centre, of_half) in keyboard.centres.iter_mut().zip(half.centres) {
            *centre = of_half.or(*centre);
        }
        keyboard
    }

    /// The letter keys of a phone, for a platform that does not say where its own are.
    pub fn of_a_phone() -> Self {
        const ROW_HEIGHT: f32 = 1.4;
        let rows = [("qwertyuiop", 0.0), ("asdfghjkl", 0.5), ("zxcvbnm", 1.5)];
        let mut centres = [None; UNIT_COUNT];
        for (row, (letters, inset)) in rows.into_iter().enumerate() {
            for (column, letter) in letters.bytes().enumerate() {
                centres[usize::from(letter - b'a')] = Some(Point {
                    x: inset + column as f32 + 0.5,
                    y: (row as f32 + 0.5) * ROW_HEIGHT,
                });
            }
        }
        Self {
            centres,
            key_width: 1.0,
            row_height: ROW_HEIGHT,
            origin: (0.0, 0.0),
            width: 10.0,
            height: 3.0 * ROW_HEIGHT,
        }
    }

    /// A position in touch coordinates, in key widths from the corner of the letter keys.
    pub fn point(&self, x: f32, y: f32) -> Point {
        Point {
            x: (x - self.origin.0) / self.key_width,
            y: (y - self.origin.1) / self.key_width,
        }
    }

    /// The centre of the key that types `unit`; None when the layout has no such key.
    pub fn centre(&self, unit: u8) -> Option<Point> {
        self.centres.get(usize::from(unit)).copied().flatten()
    }

    /// The height of a key, in key widths.
    pub fn row_height(&self) -> f32 {
        self.row_height
    }

    /// The middle of the space bar and half its width: the bar of a phone's keyboard, centred
    /// one row below the letters.
    pub fn space_bar(&self) -> (Point, f32) {
        const HALF_WIDTH: f32 = 2.5;
        let middle = Point {
            x: self.width / 2.0,
            y: self.height + self.row_height / 2.0,
        };
        (middle, HALF_WIDTH)
    }

    /// The units the layout has keys for, with their centres.
    pub fn keys(&self) -> impl Iterator<Item = (u8, Point)> + '_ {
        self.centres
            .iter()
            .enumerate()
            .filter_map(|(unit, centre)| centre.map(|centre| (unit as u8, centre)))
    }

    /// `point` as a share of the box around the letter keys: 0 to 1 across and down.
    pub fn share(&self, point: Point) -> Point {
        Point {
            x: point.x / self.width,
            y: point.y / self.height,
        }
    }
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;

    /// A phone's letter rows, 10 points of touch coordinates to a key width.
    pub(crate) fn qwerty() -> Keyboard {
        Keyboard::new(&qwerty_keys()).expect("usable keys")
    }

    pub(crate) fn qwerty_keys() -> Vec<Key> {
        let rows = [("qwertyuiop", 0.0), ("asdfghjkl", 5.0), ("zxcvbnm", 15.0)];
        let mut keys = Vec::new();
        for (row, (letters, inset)) in rows.into_iter().enumerate() {
            for (column, letter) in letters.chars().enumerate() {
                keys.push(Key {
                    unit: unit_of_letter(letter).expect("a letter"),
                    x: 100.0 + inset + 10.0 * column as f32,
                    y: 50.0 + 15.0 * row as f32,
                    width: 10.0,
                    height: 15.0,
                });
            }
        }
        keys
    }

    #[test]
    fn a_key_types_one_letter_or_o_dot() {
        assert_eq!(unit_of_key("a"), Some(0));
        assert_eq!(unit_of_key("Z"), Some(25));
        for o_dot in ["o\u{0358}", "O\u{0358}"] {
            assert_eq!(unit_of_key(o_dot), Some(O_DOT));
        }
        for other in ["", "1", "ph", "oo", "\u{207f}", "o\u{0358}a", "é", "ㄅ"] {
            assert_eq!(unit_of_key(other), None, "{other}");
        }
    }

    #[test]
    fn the_keys_of_a_phone_stand_where_they_do_on_one() {
        let (phone, drawn) = (Keyboard::of_a_phone(), qwerty());
        for ((unit, at), (other, centre)) in phone.keys().zip(drawn.keys()) {
            assert_eq!((unit, at.x), (other, centre.x));
            assert!((at.y / phone.row_height() - centre.y / drawn.row_height()).abs() < 1e-5);
        }
        assert_eq!(phone.keys().count(), 26);
        assert_eq!(phone.space_bar().0.x, drawn.space_bar().0.x);
    }

    #[test]
    fn distances_are_in_key_widths_from_the_corner_of_the_letters() {
        let keyboard = qwerty();
        let centre = |letter| keyboard.centre(unit_of_letter(letter).unwrap()).unwrap();
        assert_eq!(centre('q'), Point { x: 0.5, y: 0.75 });
        assert_eq!(centre('a'), Point { x: 1.0, y: 2.25 });
        assert_eq!(centre('m'), Point { x: 8.0, y: 3.75 });
        assert_eq!(keyboard.point(200.0, 95.0), Point { x: 10.0, y: 4.5 });
        assert_eq!(keyboard.centre(O_DOT), None);
        assert_eq!(keyboard.keys().count(), 26);
    }

    #[test]
    fn shares_span_the_letter_rows() {
        let keyboard = qwerty();
        assert_eq!(
            keyboard.share(keyboard.point(100.0, 50.0)),
            Point { x: 0.0, y: 0.0 }
        );
        assert_eq!(
            keyboard.share(keyboard.point(200.0, 95.0)),
            Point { x: 1.0, y: 1.0 }
        );
    }

    #[test]
    fn a_half_has_its_own_keys_on_the_scale_of_all() {
        let keys = qwerty_keys();
        let (_, right) = keys.split_at(5);
        let half = qwerty().with_only(&right[..5]);
        let units: Vec<u8> = half.keys().map(|(unit, _)| unit).collect();
        assert_eq!(units, b"iopuy".map(|letter| letter - b'a'));
        for (unit, centre) in half.keys() {
            assert_eq!(qwerty().centre(unit), Some(centre));
        }
        assert_eq!(half.share(Point { x: 10.0, y: 0.0 }).x, 1.0);
        assert_eq!(half.row_height(), qwerty().row_height());
    }

    #[test]
    fn keys_without_a_size_or_a_letter_do_not_count() {
        let key = Key {
            unit: 0,
            x: 0.0,
            y: 0.0,
            width: 10.0,
            height: 10.0,
        };
        assert!(Keyboard::new(&[]).is_none());
        for unusable in [
            Key {
                unit: UNIT_COUNT as u8,
                ..key
            },
            Key { width: 0.0, ..key },
            Key {
                height: f32::NAN,
                ..key
            },
            Key {
                x: f32::INFINITY,
                ..key
            },
        ] {
            assert!(Keyboard::new(&[unusable]).is_none(), "{unusable:?}");
            assert_eq!(Keyboard::new(&[unusable, key]).unwrap().keys().count(), 1);
        }
    }
}
