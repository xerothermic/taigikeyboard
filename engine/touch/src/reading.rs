//! What touches may mean, with how likely each reading is.

/// A word that touches may mean.
#[derive(Clone, Debug, PartialEq)]
pub struct Reading {
    /// What it writes.
    pub text: String,
    /// How likely it is what was meant, from 0 to 1.
    pub probability: f32,
}

/// The readings of `costs`, each text with its −ln p up to a constant, likeliest first. A text
/// that comes more than once counts at its lowest cost.
pub(crate) fn ranked(costs: impl IntoIterator<Item = (f32, String)>) -> Vec<Reading> {
    let mut distinct: Vec<(f32, String)> = Vec::new();
    for (cost, text) in costs {
        match distinct.iter_mut().find(|(_, other)| *other == text) {
            Some((lower, _)) => *lower = lower.min(cost),
            None => distinct.push((cost, text)),
        }
    }
    distinct.sort_by(|a, b| a.0.total_cmp(&b.0));
    let Some(&(lowest, _)) = distinct.first() else {
        return Vec::new();
    };
    let share = |cost: f32| (lowest - cost).exp();
    let total: f32 = distinct.iter().map(|&(cost, _)| share(cost)).sum();
    distinct
        .into_iter()
        .map(|(cost, text)| Reading {
            text,
            probability: share(cost) / total,
        })
        .collect()
}
